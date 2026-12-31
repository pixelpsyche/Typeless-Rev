import CadenceCore
import CryptoKit
import Foundation

/// Downloads and verifies curated local MLX 4-bit models from Hugging Face into `AppPaths.mlxModelsDir`.
///
/// Everything stages into `<folder>.installing` and swaps atomically last so `MLXRefiner.isInstalled`
/// never observes a partial download. State mutations and callbacks happen on the main thread.
final class MLXModelInstaller {
    static let shared = MLXModelInstaller()

    enum State: Equatable {
        case notInstalled
        case downloading(model: LocalMLXModel, fraction: Double)
        case verifying(model: LocalMLXModel)
        case installed(bytes: Int64)
        case failed(String)
    }

    enum Failure: Error {
        case disallowedModel(LocalMLXModel)
        case notEnoughSpace(requiredBytes: Int64)
        case checksum(String)
        case http(file: String, status: Int)

        var message: String {
            switch self {
            case .disallowedModel(let model):
                return "Model \(model.displayName) violates the local MLX size policy."
            case .notEnoughSpace(let required):
                let gb = Double(required) / 1e9
                return String(format: "Not enough free disk space (%.1f GB needed).", gb)
            case .checksum(let file):
                return "Checksum mismatch for \(file). Try downloading again."
            case .http(let file, let status):
                return "Download server returned HTTP \(status) for \(file)."
            }
        }
    }

    private(set) var state: State = MLXModelInstaller.currentState(for: MLXRefiner.currentModel)
    var onChange: (() -> Void)?

    private var task: Task<Void, Never>?
    private var activeModel: LocalMLXModel?
    private var download: FileDownload?

    var isRunning: Bool { task != nil }

    // MARK: - Control

    func install(_ model: LocalMLXModel = MLXRefiner.currentModel) {
        guard task == nil else { return }
        if MLXRefiner.isInstalled(model) {
            set(Self.currentState(for: model))
            return
        }
        activeModel = model
        task = Task { [self] in
            await run(model)
            await MainActor.run {
                self.task = nil
                self.activeModel = nil
                self.download = nil
            }
        }
    }

    func cancel() {
        task?.cancel()
        download?.cancel()
    }

    /// Re-reads install state when the selected model changes.
    func refresh(for model: LocalMLXModel = MLXRefiner.currentModel) {
        guard task == nil || activeModel != model else { return }
        if task == nil {
            set(Self.currentState(for: model))
        }
    }

    /// Unloads if currently loaded and moves the model directory to the Trash.
    func remove(_ model: LocalMLXModel = MLXRefiner.currentModel) {
        guard task == nil else { return }
        Task {
            if MLXRefiner.loadedModel == model {
                await MLXRefiner.shared.unload()
            }
        }
        VoiceSettings.setMLXOffloaded(false)
        let dir = AppPaths.mlxModelDir(for: model)
        try? FileManager.default.trashItem(at: dir, resultingItemURL: nil)
        Log.mlx.info("local MLX model moved to Trash: \(model.rawValue, privacy: .public)")
        set(Self.currentState(for: MLXRefiner.currentModel))
    }

    static func currentState(for model: LocalMLXModel) -> State {
        guard MLXRefiner.isInstalled(model) else { return .notInstalled }
        return .installed(bytes: directorySize(AppPaths.mlxModelDir(for: model)))
    }

    // MARK: - Download & verify

    private func run(_ model: LocalMLXModel) async {
        let fm = FileManager.default
        let finalDir = AppPaths.mlxModelDir(for: model)
        let parentDir = finalDir.deletingLastPathComponent()
        let staging = parentDir.appendingPathComponent("\(model.folderName).installing")
        defer { try? fm.removeItem(at: staging) }

        do {
            guard LocalMLXModel.isAllowed(model) else { throw Failure.disallowedModel(model) }
            try Self.requireFreeSpace(model.requiredFreeBytes, near: parentDir)
            try? fm.removeItem(at: staging)
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)

            set(.downloading(model: model, fraction: 0))
            Log.mlx.info("downloading local MLX model \(model.repository, privacy: .public)@\(model.revision.prefix(8), privacy: .public)")

            // Fetch config and tokenizer metadata first (fast).
            for file in model.configFiles {
                try Task.checkCancellation()
                let data = try await Self.fetch(file: file.name, of: model)
                if let expected = file.sha256, SHA256.hash(data: data).hex != expected {
                    throw Failure.checksum(file.name)
                }
                let out = staging.appendingPathComponent(file.name)
                try data.write(to: out, options: .atomic)
            }

            // Stream primary quantized safetensors weights with progress updates.
            let weights = model.weightsFile
            let partial = staging.appendingPathComponent("\(weights.name).partial")
            let transfer = FileDownload { [weak self] fraction in
                self?.set(.downloading(model: model, fraction: min(0.99, fraction)))
            }
            await MainActor.run { self.download = transfer }
            try await transfer.run(url: model.downloadURL(for: weights.name), to: partial)
            try Task.checkCancellation()

            set(.verifying(model: model))
            let target = staging.appendingPathComponent(weights.name)
            try await Task.detached(priority: .utility) {
                if let expected = weights.sha256 {
                    let actual = try Self.sha256(of: partial)
                    guard actual == expected else { throw Failure.checksum(weights.name) }
                }
                try FileManager.default.moveItem(at: partial, to: target)
            }.value

            try "\(model.repository)@\(model.revision)\n".write(
                to: staging.appendingPathComponent("REVISION"), atomically: true, encoding: .utf8)

            try Task.checkCancellation()
            try? fm.removeItem(at: finalDir)
            try fm.moveItem(at: staging, to: finalDir)

            let installedBytes = Self.directorySize(finalDir)
            Log.mlx.info("installed local MLX model \(model.rawValue, privacy: .public) (\(installedBytes) bytes)")
            set(Self.currentState(for: MLXRefiner.currentModel))
        } catch is CancellationError {
            set(Self.currentState(for: MLXRefiner.currentModel))
        } catch let error as URLError where error.code == .cancelled {
            set(Self.currentState(for: MLXRefiner.currentModel))
        } catch {
            let message = (error as? Failure)?.message ?? error.localizedDescription
            Log.mlx.error("local MLX install failed: \(message, privacy: .public)")
            set(.failed(message))
        }
    }

    private func set(_ new: State) {
        DispatchQueue.main.async {
            guard self.state != new else { return }
            self.state = new
            self.onChange?()
            NotificationCenter.default.post(name: .mlxModelChanged, object: nil)
        }
    }

    // MARK: - Helpers

    private static func fetch(file: String, of model: LocalMLXModel) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(from: model.downloadURL(for: file))
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw Failure.http(file: file, status: status)
        }
        return data
    }

    private static func requireFreeSpace(_ requiredFreeBytes: Int64, near directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let free = try directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage ?? 0
        if free < requiredFreeBytes {
            throw Failure.notEnoughSpace(requiredBytes: requiredFreeBytes)
        }
    }

    private static func directorySize(_ folder: URL) -> Int64 {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        var total: Int64 = 0
        while let file = files?.nextObject() as? URL {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        return total
    }

    private static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 16 << 20), !chunk.isEmpty {
            hasher.update(data: chunk)
        }
        return hasher.finalize().hex
    }
}

private extension Digest {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

private final class FileDownload: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: (Double) -> Void
    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var failure: Error?
    private var task: URLSessionDownloadTask?
    private var lastReported = -1.0

    init(progress: @escaping (Double) -> Void) {
        self.progress = progress
    }

    func run(url: URL, to destination: URL) async throws {
        self.destination = destination
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                let session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
                let task = session.downloadTask(with: url)
                self.task = task
                task.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        task?.cancel()
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
        totalBytesWritten written: Int64, totalBytesExpectedToWrite expected: Int64
    ) {
        guard expected > 0 else { return }
        let fraction = Double(written) / Double(expected)
        guard fraction - lastReported >= 0.005 || fraction >= 1 else { return }
        lastReported = fraction
        progress(fraction)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            let fileName = downloadTask.originalRequest?.url?.lastPathComponent ?? "weights"
            failure = MLXModelInstaller.Failure.http(file: fileName, status: status)
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination!)
            try FileManager.default.moveItem(at: location, to: destination!)
        } catch {
            failure = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        if let error = error ?? failure {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}
