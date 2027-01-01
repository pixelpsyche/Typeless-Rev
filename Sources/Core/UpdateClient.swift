import CryptoKit
import Foundation
import Security

/// Updates Cadence from its GitHub Releases: discovers the latest release using conditional ETag requests,
/// verifies its optional `.sha256` sidecar and Developer ID code signature against the running app's
/// designated requirement (preserving microphone & Input Method permissions across updates), and atomically
/// replaces the installed bundle.
public struct UpdateClient: Sendable {
    public static let repositoryURL = URL(string: "https://github.com/pixelpsyche/Typeless-Rev")!
    public static let releasesURL = URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases")!
    public static let issuesURL = URL(string: "https://github.com/pixelpsyche/Typeless-Rev/issues")!
    public static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/pixelpsyche/Typeless-Rev/releases/latest")!

    public var latestRelease: URL
    public var session: URLSession

    public init(latestRelease: URL = UpdateClient.latestReleaseURL, session: URLSession = .shared) {
        self.latestRelease = latestRelease
        self.session = session
    }

    public struct Release: Equatable, Sendable {
        public let version: String
        /// The DMG asset (HTTPS only).
        public let download: URL
        /// The GitHub Release web page.
        public let page: URL
        /// Optional `.sha256` sidecar asset published alongside the DMG.
        public let checksumURL: URL?
        /// Markdown release notes from GitHub.
        public let notes: String?
        /// When the release was published on GitHub.
        public let publishedAt: Date?

        public init(
            version: String,
            download: URL,
            page: URL,
            checksumURL: URL? = nil,
            notes: String? = nil,
            publishedAt: Date? = nil
        ) {
            self.version = version
            self.download = download
            self.page = page
            self.checksumURL = checksumURL
            self.notes = notes
            self.publishedAt = publishedAt
        }
    }

    public enum CheckResult: Equatable, Sendable {
        case upToDate(etag: String?)
        case updateAvailable(Release, etag: String?)
        case notModified
    }

    public enum InstallPhase: Equatable, Sendable {
        case downloading(progress: Double?)
        case verifying
        case installing
    }

    public enum UpdateError: Error, CustomStringConvertible, Equatable, Sendable {
        case http(Int)
        case rateLimited(resetAt: Date?)
        case translocated
        case notWritable(String)
        case toolFailed(String, Int32)
        case noApp
        case invalidChecksumFile
        case checksumMismatch(expected: String, actual: String)
        case untrusted(OSStatus)
        case wrongVersion(expected: String, found: String)

        public var description: String {
            switch self {
            case .http(let status):
                return "GitHub returned HTTP \(status)."
            case .rateLimited(let resetAt):
                if let resetAt {
                    let formatted = resetAt.formatted(date: .omitted, time: .shortened)
                    return "GitHub API rate limit reached; try again after \(formatted)."
                }
                return "GitHub API rate limit reached; try again later."
            case .translocated:
                return "Cadence is running from a temporary translocated copy; install it to ~/Library/Input Methods first."
            case .notWritable(let folder):
                return "Couldn't write to \(folder); install Cadence to ~/Library/Input Methods or update manually."
            case .toolFailed(let tool, let status):
                return "\(tool) failed (exit \(status))."
            case .noApp:
                return "The downloaded DMG contains no app bundle."
            case .invalidChecksumFile:
                return "The release's SHA-256 checksum file couldn't be read."
            case .checksumMismatch:
                return "The downloaded DMG failed SHA-256 verification."
            case .untrusted(let status):
                return "The downloaded app isn't signed with the same Developer ID (\(status))."
            case .wrongVersion(let expected, let found):
                return "The downloaded DMG contains version \(found), expected \(expected)."
            }
        }
    }

    /// Checks GitHub's latest release using conditional ETag caching so periodic background polling
    /// stays well inside GitHub's anonymous API quota.
    public func checkForUpdate(currentVersion: String, etag: String? = nil) async throws -> CheckResult {
        var request = URLRequest(url: latestRelease)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("Cadence/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        if let etag, !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        let (data, response) = try await fetchData(for: request)
        let http = response as? HTTPURLResponse
        let responseETag = http?.value(forHTTPHeaderField: "ETag")

        if let status = http?.statusCode {
            if status == 304 { return .notModified }
            if status == 404 { return .upToDate(etag: nil) }
            if (status == 403 || status == 429), http?.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
                let reset = http?.value(forHTTPHeaderField: "X-RateLimit-Reset")
                    .flatMap(TimeInterval.init)
                    .map(Date.init(timeIntervalSince1970:))
                throw UpdateError.rateLimited(resetAt: reset)
            }
            if !(200..<300).contains(status) {
                throw UpdateError.http(status)
            }
        }

        guard let release = try Self.release(from: data),
            AppVersion.isVersion(release.version, newerThan: currentVersion)
        else {
            return .upToDate(etag: responseETag)
        }
        return .updateAvailable(release, etag: responseETag)
    }

    /// Returns the latest release when it is newer than `version`, or `nil` otherwise.
    public func newerRelease(than version: String) async throws -> Release? {
        switch try await checkForUpdate(currentVersion: version) {
        case .updateAvailable(let release, _): return release
        case .upToDate, .notModified: return nil
        }
    }

    /// Fails fast before downloading if the running app bundle cannot be replaced in place.
    public static func preflightInstall(over app: URL) throws {
        guard !app.path.contains("/AppTranslocation/") else { throw UpdateError.translocated }
        let parent = app.deletingLastPathComponent()
        guard FileManager.default.isWritableFile(atPath: parent.path) else {
            throw UpdateError.notWritable(parent.path)
        }
    }

    /// Downloads the release DMG with progress, verifies its optional `.sha256` sidecar and Developer ID
    /// signature, and atomically replaces `app`. The running process keeps executing old code until it quits.
    public func install(
        _ release: Release,
        over app: URL,
        onPhase: (@Sendable (InstallPhase) -> Void)? = nil
    ) async throws {
        try Self.preflightInstall(over: app)

        let fileManager = FileManager.default
        let work = fileManager.temporaryDirectory.appendingPathComponent("cadence-update-\(UUID().uuidString)")
        // Place staging on the target app's volume so replacing the bundle is an atomic rename.
        let staging = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer {
            try? fileManager.removeItem(at: work)
            try? fileManager.removeItem(at: staging)
        }
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)

        onPhase?(.downloading(progress: 0))
        let dmg = work.appendingPathComponent("update.dmg")
        try await downloadFile(from: release.download, to: dmg) { fraction in
            onPhase?(.downloading(progress: fraction))
        }
        try Task.checkCancellation()

        onPhase?(.verifying)
        if let checksumURL = release.checksumURL {
            try await verifyChecksum(of: dmg, checksumURL: checksumURL, assetName: release.download.lastPathComponent)
        }
        try Task.checkCancellation()

        let mount = work.appendingPathComponent("mount")
        try fileManager.createDirectory(at: mount, withIntermediateDirectories: true)
        try await run(
            "/usr/bin/hdiutil",
            ["attach", dmg.path, "-mountpoint", mount.path, "-nobrowse", "-readonly", "-noautoopen", "-quiet"])
        let staged = staging.appendingPathComponent(app.lastPathComponent)
        do {
            let apps = try fileManager.contentsOfDirectory(at: mount, includingPropertiesForKeys: [.isSymbolicLinkKey])
                .filter {
                    $0.pathExtension == "app"
                        && (try? $0.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
                }
            guard let found = apps.first(where: { $0.lastPathComponent == app.lastPathComponent }) ?? apps.first else {
                throw UpdateError.noApp
            }
            // ditto preserves code signatures, symlinks, and bundle metadata verbatim.
            try await run("/usr/bin/ditto", [found.path, staged.path])
        } catch {
            try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"], cancellable: false)
            throw error
        }
        try? await run("/usr/bin/hdiutil", ["detach", mount.path, "-force", "-quiet"], cancellable: false)
        try Task.checkCancellation()

        try Self.checkSignature(of: staged)
        let foundVersion = Bundle(url: staged)?.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        guard foundVersion == release.version else {
            throw UpdateError.wrongVersion(expected: release.version, found: foundVersion)
        }

        onPhase?(.installing)
        _ = try fileManager.replaceItemAt(app, withItemAt: staged)
    }

    /// Builds the `/bin/sh` helper arguments that wait for the old IME process to exit and refresh
    /// Text Input Sources registration for the replaced bundle. macOS automatically launches the new
    /// `Cadence.app` binary as soon as the old IME terminates or becomes active.
    public static func relaunchArguments(pid: Int32, appPath: String) -> [String] {
        [
            "-c",
            #"for i in $(/usr/bin/seq 300); do /bin/kill -0 "$0" 2>/dev/null || break; /bin/sleep 0.1; done; "$1/Contents/MacOS/Cadence" --register >/dev/null 2>&1 || true"#,
            String(pid),
            appPath,
        ]
    }

    /// Spawns a detached shell helper that refreshes input source registration once this IME process exits.
    /// Call immediately before terminating the current `NSApplication`.
    public static func relaunch(_ app: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = relaunchArguments(pid: getpid(), appPath: app.path)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }

    // MARK: - Parsing & Verification Helpers

    /// Parses GitHub's `/releases/latest` JSON when the release is published (non-draft, non-prerelease)
    /// and contains an HTTPS `.dmg` asset.
    public static func release(from data: Data) throws -> Release? {
        struct GitHubRelease: Decodable {
            struct Asset: Decodable {
                let name: String
                let browserDownloadUrl: URL
            }
            let tagName: String
            let htmlUrl: URL
            let body: String?
            let publishedAt: String?
            let draft: Bool?
            let prerelease: Bool?
            let assets: [Asset]
        }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let release = try decoder.decode(GitHubRelease.self, from: data)
        if release.draft == true || release.prerelease == true { return nil }

        let version = release.tagName.hasPrefix("v") || release.tagName.hasPrefix("V")
            ? String(release.tagName.dropFirst())
            : release.tagName

        let dmgs = release.assets.filter {
            $0.name.hasSuffix(".dmg") && $0.browserDownloadUrl.scheme == "https"
        }
        // Prefer the versioned DMG (e.g. Cadence-2.0.1.dmg) so it pairs cleanly with its .sha256 sidecar.
        guard let dmg = dmgs.first(where: { $0.name.contains(version) }) ?? dmgs.first else {
            return nil
        }

        let checksumAssets = release.assets.filter {
            $0.name.hasSuffix(".sha256") && $0.browserDownloadUrl.scheme == "https"
        }
        let checksumURL = (
            checksumAssets.first(where: { $0.name == "\(dmg.name).sha256" })
                ?? checksumAssets.first(where: { $0.name.contains(version) })
                ?? (checksumAssets.count == 1 ? checksumAssets.first : nil)
        )?.browserDownloadUrl

        let trimmedNotes = release.body?.trimmingCharacters(in: .whitespacesAndNewlines)
        let notes = (trimmedNotes?.isEmpty == false) ? trimmedNotes : nil

        let publishedAt: Date? = release.publishedAt.flatMap { raw in
            let formatter = ISO8601DateFormatter()
            return formatter.date(from: raw)
        }

        return Release(
            version: version,
            download: dmg.browserDownloadUrl,
            page: release.htmlUrl,
            checksumURL: checksumURL,
            notes: notes,
            publishedAt: publishedAt)
    }

    /// Parses a standard `shasum -a 256` file (`<64-hex>  <filename>`) or bare 64-char hex digest.
    public static func parseSHA256(from text: String, expectedFileName: String? = nil) -> String? {
        let lines = text
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        var fallback: String?
        for line in lines {
            let parts = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let first = parts.first, first.count == 64,
                first.allSatisfy({ $0.isASCII && $0.isHexDigit })
            else { continue }
            let digest = first.lowercased()
            if let expectedFileName, parts.count > 1 {
                let name = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " *"))
                if name == expectedFileName || name.hasSuffix("/\(expectedFileName)") {
                    return digest
                }
            }
            if fallback == nil { fallback = digest }
        }
        return fallback
    }

    /// Computes SHA-256 of a file by streaming 64 KB chunks so large DMGs stay at constant low memory.
    public static func sha256Hex(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let didRead = try autoreleasepool { () -> Bool in
                let chunk = try handle.read(upToCount: 64 * 1024)
                guard let chunk, !chunk.isEmpty else { return false }
                hasher.update(data: chunk)
                return true
            }
            if !didRead { break }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Private Networking & Validation

    private func fetchData(for request: URLRequest) async throws -> (Data, URLResponse) {
        guard session === URLSession.shared else {
            return try await session.data(for: request)
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        let ephemeral = URLSession(configuration: config)
        defer { ephemeral.finishTasksAndInvalidate() }
        return try await ephemeral.data(for: request)
    }

    private func verifyChecksum(of dmg: URL, checksumURL: URL, assetName: String) async throws {
        var request = URLRequest(url: checksumURL)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await fetchData(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            throw UpdateError.http(status)
        }
        guard let text = String(data: data, encoding: .utf8),
            let expected = Self.parseSHA256(from: text, expectedFileName: assetName)
        else {
            throw UpdateError.invalidChecksumFile
        }
        let actual = try Self.sha256Hex(of: dmg)
        guard actual == expected else {
            throw UpdateError.checksumMismatch(expected: expected, actual: actual)
        }
    }

    private func downloadFile(
        from url: URL,
        to destination: URL,
        onProgress: @escaping @Sendable (Double?) -> Void
    ) async throws {
        let config: URLSessionConfiguration =
            (session === URLSession.shared)
            ? .ephemeral
            : (session.configuration.copy() as? URLSessionConfiguration ?? .ephemeral)
        config.urlCache = nil
        let delegate = UpdateDownloadDelegate(destination: destination, onProgress: onProgress)
        let downloadSession = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { downloadSession.finishTasksAndInvalidate() }

        let taskBox = UpdateDownloadTaskBox()
        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    delegate.setContinuation(continuation)
                    let task = downloadSession.downloadTask(with: url)
                    taskBox.set(task)
                    task.resume()
                }
            } onCancel: {
                taskBox.cancel()
            }
        } catch {
            downloadSession.invalidateAndCancel()
            throw error
        }
    }

    /// Requires the downloaded bundle to satisfy the running app's designated requirement
    /// (same bundle identifier and Developer ID signing certificate).
    private static func checkSignature(of app: URL) throws {
        var running: SecCode?
        var runningStatic: SecStaticCode?
        var requirement: SecRequirement?
        var update: SecStaticCode?
        var status = SecCodeCopySelf([], &running)
        if status == errSecSuccess, let running {
            status = SecCodeCopyStaticCode(running, [], &runningStatic)
        }
        if status == errSecSuccess, let runningStatic {
            status = SecCodeCopyDesignatedRequirement(runningStatic, [], &requirement)
        }
        if status == errSecSuccess {
            status = SecStaticCodeCreateWithPath(app as CFURL, [], &update)
        }
        guard status == errSecSuccess, let requirement, let update else {
            throw UpdateError.untrusted(status)
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        status = SecStaticCodeCheckValidity(update, flags, requirement)
        guard status == errSecSuccess else {
            throw UpdateError.untrusted(status)
        }
    }

    private func run(_ tool: String, _ arguments: [String], cancellable: Bool = true) async throws {
        let processBox = UpdateProcessBox()
        let status: Int32 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                process.terminationHandler = { finished in
                    finished.terminationHandler = nil
                    continuation.resume(returning: finished.terminationStatus)
                }
                do {
                    try process.run()
                    processBox.set(process)
                } catch {
                    process.terminationHandler = nil
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            if cancellable {
                processBox.terminate()
            }
        }
        if cancellable {
            try Task.checkCancellation()
        }
        guard status == 0 else {
            throw UpdateError.toolFailed(URL(fileURLWithPath: tool).lastPathComponent, status)
        }
    }
}

// MARK: - Concurrency Helpers

private final class UpdateProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var terminated = false

    func set(_ process: Process) {
        lock.lock()
        self.process = process
        let shouldTerminate = terminated
        lock.unlock()
        if shouldTerminate && process.isRunning { process.terminate() }
    }

    func terminate() {
        lock.lock()
        terminated = true
        let active = process
        lock.unlock()
        if let active, active.isRunning { active.terminate() }
    }
}

private final class UpdateDownloadTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var cancelled = false

    func set(_ task: URLSessionDownloadTask) {
        lock.lock()
        self.task = task
        let shouldCancel = cancelled
        lock.unlock()
        if shouldCancel { task.cancel() }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let active = task
        lock.unlock()
        active?.cancel()
    }
}

private final class UpdateDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let destination: URL
    private let onProgress: @Sendable (Double?) -> Void
    private var lastReportedPercent = -1
    private var moveError: Error?
    private var finished = false
    private var continuation: CheckedContinuation<Void, Error>?

    init(destination: URL, onProgress: @escaping @Sendable (Double?) -> Void) {
        self.destination = destination
        self.onProgress = onProgress
    }

    func setContinuation(_ continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard totalBytesExpectedToWrite > 0 else {
            onProgress(nil)
            return
        }
        let fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        let percent = Int((fraction * 50).rounded())  // Throttle updates to 2% increments
        lock.lock()
        let shouldReport = percent != lastReportedPercent
        if shouldReport { lastReportedPercent = percent }
        lock.unlock()
        if shouldReport { onProgress(fraction) }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
            lock.lock()
            moveError = UpdateClient.UpdateError.http(status)
            lock.unlock()
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            onProgress(1.0)
        } catch {
            lock.lock()
            moveError = error
            lock.unlock()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let cont = continuation
        continuation = nil
        let savedMoveError = moveError
        lock.unlock()

        if let error {
            if (error as NSError).code == NSURLErrorCancelled {
                cont?.resume(throwing: CancellationError())
            } else {
                cont?.resume(throwing: error)
            }
        } else if let savedMoveError {
            cont?.resume(throwing: savedMoveError)
        } else {
            cont?.resume(returning: ())
        }
    }
}
