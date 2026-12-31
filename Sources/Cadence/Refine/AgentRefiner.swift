import CadenceCore
import Darwin
import Foundation

extension Notification.Name {
    static let agentAvailabilityChanged = Notification.Name("CadenceAgentAvailabilityChanged")
}

/// Delegates transcript polishing, correction, and bilingual rewriting to local CLI agents
/// (`claude`, `codex`, `agy`) installed on the user's Mac.
///
/// Runs completely off the main thread in an empty scratch directory, uses an augmented `PATH`
/// (since macOS launches IMEs with a stripped `PATH`), drains stdout/stderr asynchronously, and
/// terminates active subprocesses immediately when the user types or focus leaves.
actor AgentRefiner {
    static let shared = AgentRefiner()

    /// Discovered CLI executables keyed by concrete backend. Main thread only; changes post `.agentAvailabilityChanged`.
    nonisolated(unsafe) private(set) static var available: [AgentBackend: String] = discoverSync() {
        didSet {
            if available != oldValue {
                NotificationCenter.default.post(name: .agentAvailabilityChanged, object: nil)
            }
        }
    }

    private static let processLock = NSLock()
    nonisolated(unsafe) private static var activeProcesses: [UUID: Process] = [:]
    nonisolated(unsafe) private static var cancelledIDs: Set<UUID> = []

    private var cachedAgyModel: String?
    private var didResolveAgyModel = false
    private var agyModelTask: Task<String?, Never>?

    /// Synchronous discovery helper for startup / menu fallback.
    nonisolated static func discoverSync() -> [AgentBackend: String] {
        var found: [AgentBackend: String] = [:]
        for backend in AgentBackend.cliBackends {
            if let path = AgentCLI.resolveExecutable(
                for: backend,
                customPath: VoiceSettings.agentPathOverride(for: backend))
            {
                found[backend] = path
            }
        }
        return found
    }

    /// Re-scans installed CLI binaries off the main thread and updates `available`.
    @discardableResult
    func refreshAvailability() async -> [AgentBackend: String] {
        let found = Self.discoverSync()
        await MainActor.run { Self.available = found }
        if let agyPath = found[.agy], !didResolveAgyModel {
            _ = await resolveAgyDefaultModel(executablePath: agyPath)
        }
        return found
    }

    /// Discovers and caches a fast low-latency `agy` model ID so default refinements stay snappy.
    private func resolveAgyDefaultModel(executablePath: String) async -> String? {
        if didResolveAgyModel { return cachedAgyModel }
        if let agyModelTask { return await agyModelTask.value }

        let scratchDir = Self.ensureScratchDirectory()
        let task = Task<String?, Never> {
            let spec = AgentCommandSpec(
                executablePath: executablePath,
                arguments: ["models"],
                stdin: nil,
                outputFilePath: nil,
                environmentOverrides: ["AGY_SAFE": "1"])
            guard let output = await Self.execute(
                spec: spec,
                id: UUID(),
                workingDirectory: scratchDir,
                timeout: .seconds(12))
            else {
                return nil
            }
            return AgentCLI.pickFastAgyModel(from: output)
        }
        agyModelTask = task
        let picked = await task.value
        agyModelTask = nil
        if picked != nil {
            cachedAgyModel = picked
            didResolveAgyModel = true
            Log.agent.info("agy auto-selected fast model: \(picked!, privacy: .public)")
        } else {
            didResolveAgyModel = true
        }
        return cachedAgyModel
    }

    /// Resolves the active concrete backend + executable path for current settings, or nil if disabled/unavailable.
    nonisolated static func activeBackend(override: AgentBackend? = nil) -> (backend: AgentBackend, executablePath: String)? {
        let choice = override ?? VoiceSettings.agentBackend
        let map = available.isEmpty ? discoverSync() : available
        switch choice {
        case .off:
            return nil
        case .auto:
            return AgentCLI.pickAutoBackend(available: map)
        case .claude, .codex, .agy:
            guard let path = map[choice] else { return nil }
            return (choice, path)
        }
    }

    /// Immediately terminates any running CLI subprocess associated with `id`.
    nonisolated func cancel(id: UUID) {
        let process: Process? = Self.processLock.withLock {
            Self.cancelledIDs.insert(id)
            return Self.activeProcesses.removeValue(forKey: id)
        }
        guard let process else { return }
        Self.terminateProcessTree(process)
        Log.agent.info("agent refine cancelled: \(id.uuidString, privacy: .public)")
    }

    /// Refines `transcript` using an external CLI agent. Never throws; returns nil `accepted` on timeout, cancellation, or error.
    func refine(
        id: UUID = UUID(),
        transcript: String,
        mode: RefineMode,
        context: DictationContext?,
        backendOverride: AgentBackend? = nil
    ) async -> (backend: AgentBackend?, reply: String?, accepted: String?, elapsed: TimeInterval) {
        let started = Date()
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return (nil, nil, nil, 0)
        }
        guard let target = Self.activeBackend(override: backendOverride) else {
            return (nil, nil, nil, 0)
        }

        let backend = target.backend
        let scratchDir = Self.ensureScratchDirectory()
        let codexOutputURL: URL? = backend == .codex
            ? FileManager.default.temporaryDirectory.appendingPathComponent("cadence-codex-\(id.uuidString).txt")
            : nil
        defer {
            if let codexOutputURL { try? FileManager.default.removeItem(at: codexOutputURL) }
            Self.processLock.withLock {
                _ = Self.activeProcesses.removeValue(forKey: id)
                _ = Self.cancelledIDs.remove(id)
            }
        }

        let style = context?.style ?? .plain
        let instructions = RefinePrompt.instructions(mode: mode, style: style, context: context)
        let timeout = RefinePrompt.timeout(for: transcript)
        let totalSeconds = max(10, Int((Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18).rounded(.up)))
        let timeoutSeconds = backend == .agy ? max(10, totalSeconds - 5) : totalSeconds
        var modelOverride = VoiceSettings.agentModelOverride(for: backend)
        if backend == .agy, (modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            modelOverride = await resolveAgyDefaultModel(executablePath: target.executablePath)
        }

        guard let spec = AgentCLI.buildCommand(
            backend: backend,
            executablePath: target.executablePath,
            instructions: instructions,
            transcript: transcript,
            workingDirectory: scratchDir.path,
            outputFilePath: codexOutputURL?.path,
            modelOverride: modelOverride,
            timeoutSeconds: timeoutSeconds)
        else {
            return (backend, nil, nil, 0)
        }

        let rawReply = await Self.execute(spec: spec, id: id, workingDirectory: scratchDir, timeout: timeout)
        let elapsed = Date().timeIntervalSince(started)

        guard let rawReply else {
            Log.agent.info(
                "agent \(backend.rawValue, privacy: .public) produced no output in \(String(format: "%.2f", elapsed), privacy: .public)s (\(transcript.count) chars in)")
            return (backend, nil, nil, elapsed)
        }

        let accepted = RefinePrompt.accept(rawReply, for: transcript, mode: mode, context: context)
        Log.agent.info(
            "agent \(backend.rawValue, privacy: .public) \(accepted == nil ? "rejected" : "accepted", privacy: .public) in \(String(format: "%.2f", elapsed), privacy: .public)s, \(transcript.count) chars in, \(rawReply.count) out")
        return (backend, rawReply, accepted, elapsed)
    }

    // MARK: - Subprocess execution

    private nonisolated static func execute(
        spec: AgentCommandSpec,
        id: UUID,
        workingDirectory: URL,
        timeout: Duration
    ) async -> String? {
        let alreadyCancelled: Bool = processLock.withLock { cancelledIDs.contains(id) }
        guard !alreadyCancelled else { return nil }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: spec.executablePath)
        process.arguments = spec.arguments
        process.currentDirectoryURL = workingDirectory

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = AgentCLI.augmentedPath(homeDirectory: NSHomeDirectory(), existingPath: env["PATH"])
        for (key, value) in spec.environmentOverrides {
            env[key] = value
        }
        process.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdinPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = stdinPipe

        let stdoutData = LockedData()
        let stderrData = LockedData()
        stdoutPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stdoutData.append(chunk)
            }
        }
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                stderrData.append(chunk)
            }
        }

        return await withCheckedContinuation { continuation in
            let gate = SubprocessGate()

            process.terminationHandler = { proc in
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                let remainingOut = (try? stdoutPipe.fileHandleForReading.readToEnd()) ?? Data()
                let remainingErr = (try? stderrPipe.fileHandleForReading.readToEnd()) ?? Data()
                stdoutData.append(remainingOut)
                stderrData.append(remainingErr)

                processLock.withLock { _ = activeProcesses.removeValue(forKey: id) }

                let wasCancelled = processLock.withLock { cancelledIDs.contains(id) }
                guard !wasCancelled, proc.terminationStatus == 0 else {
                    if !wasCancelled && proc.terminationStatus != 0 {
                        let errSummary = String(data: stderrData.snapshot(), encoding: .utf8)?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        Log.agent.error(
                            "agent exited \(proc.terminationStatus): \(String(errSummary.prefix(200)), privacy: .public)")
                    }
                    if gate.claim() { continuation.resume(returning: nil) }
                    return
                }

                var reply: String?
                if let outPath = spec.outputFilePath,
                    let fileText = try? String(contentsOfFile: outPath, encoding: .utf8),
                    !fileText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                {
                    reply = fileText
                } else {
                    reply = String(data: stdoutData.snapshot(), encoding: .utf8)
                }
                if gate.claim() { continuation.resume(returning: reply) }
            }

            let registered: Bool = processLock.withLock {
                if cancelledIDs.contains(id) { return false }
                activeProcesses[id] = process
                return true
            }
            guard registered else {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                if gate.claim() { continuation.resume(returning: nil) }
                return
            }

            do {
                try process.run()
                if let stdinText = spec.stdin, let data = stdinText.data(using: .utf8) {
                    try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
                }
                try? stdinPipe.fileHandleForWriting.close()
            } catch {
                stdoutPipe.fileHandleForReading.readabilityHandler = nil
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                processLock.withLock { _ = activeProcesses.removeValue(forKey: id) }
                Log.agent.error("agent failed to launch: \(error.localizedDescription, privacy: .public)")
                if gate.claim() { continuation.resume(returning: nil) }
                return
            }

            Task.detached {
                try? await Task.sleep(for: timeout)
                if gate.claim() {
                    processLock.withLock {
                        cancelledIDs.insert(id)
                        _ = activeProcesses.removeValue(forKey: id)
                    }
                    terminateProcessTree(process)
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private nonisolated static func terminateProcessTree(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + .milliseconds(250)) {
            if process.isRunning, pid > 0 {
                _ = kill(pid, SIGKILL)
            }
        }
    }

    private nonisolated static func ensureScratchDirectory() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cadence-agent-cwd", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    func append(_ data: Data) {
        guard !data.isEmpty else { return }
        lock.withLock { buffer.append(data) }
    }

    func snapshot() -> Data {
        lock.withLock { buffer }
    }
}

private final class SubprocessGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}
