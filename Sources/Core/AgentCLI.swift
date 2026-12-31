import Foundation

/// External CLI coding/AI agent backends available on the user's machine.
public enum AgentBackend: String, CaseIterable, Sendable {
    case off
    case auto
    case claude
    case codex
    case agy

    public var title: String {
        switch self {
        case .off: return "Off (Raw Speech Only)"
        case .auto: return "Auto (Claude -> Codex -> Agy)"
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .agy: return "Antigravity (agy)"
        }
    }

    public var shortName: String {
        switch self {
        case .off: return "Off"
        case .auto: return "Auto"
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .agy: return "Agy"
        }
    }

    public var executableName: String? {
        switch self {
        case .off, .auto: return nil
        case .claude: return "claude"
        case .codex: return "codex"
        case .agy: return "agy"
        }
    }

    /// Concrete CLI backends in default `auto` preference order.
    public static let cliBackends: [AgentBackend] = [.claude, .codex, .agy]
}

/// How the selected external CLI agent refines a raw speech transcript.
public enum RefineMode: String, CaseIterable, Sendable {
    case polish
    case correct
    case translateToEnglish
    case translateToChinese

    public var title: String {
        switch self {
        case .polish: return "Polish & Clean Up"
        case .correct: return "Fix Typos & Punctuation"
        case .translateToEnglish: return "Rewrite in English"
        case .translateToChinese: return "Rewrite in Simplified Chinese"
        }
    }
}

/// Fully constructed non-interactive CLI invocation for an external agent.
public struct AgentCommandSpec: Equatable, Sendable {
    public let executablePath: String
    public let arguments: [String]
    public let stdin: String?
    public let outputFilePath: String?
    public let environmentOverrides: [String: String]

    public init(
        executablePath: String,
        arguments: [String],
        stdin: String?,
        outputFilePath: String? = nil,
        environmentOverrides: [String: String] = [:]
    ) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.stdin = stdin
        self.outputFilePath = outputFilePath
        self.environmentOverrides = environmentOverrides
    }
}

/// Pure helpers for discovering and invoking `claude`, `codex`, and `agy` headlessly.
public enum AgentCLI {
    /// Candidate binary paths for `backend`, preferring standalone CLIs first, then `PATH`,
    /// then macOS desktop `.app` bundles (`Codex.app`, `ChatGPT.app`, `Claude.app`, `Antigravity.app`).
    public static func searchPaths(
        for backend: AgentBackend,
        homeDirectory: String,
        envPath: String? = nil
    ) -> [String] {
        guard let name = backend.executableName else { return [] }
        let cliPaths: [String]
        let appPaths: [String]
        switch backend {
        case .claude:
            cliPaths = [
                "\(homeDirectory)/.local/bin/claude",
                "/opt/homebrew/bin/claude",
                "/usr/local/bin/claude",
                "\(homeDirectory)/.npm-global/bin/claude",
            ]
            appPaths = [
                "/Applications/Claude.app/Contents/Resources/claude",
                "\(homeDirectory)/Applications/Claude.app/Contents/Resources/claude",
            ]
        case .codex:
            cliPaths = [
                "/opt/homebrew/bin/codex",
                "/usr/local/bin/codex",
                "\(homeDirectory)/.local/bin/codex",
                "\(homeDirectory)/.npm-global/bin/codex",
            ]
            appPaths = [
                "/Applications/Codex.app/Contents/Resources/codex",
                "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
                "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "\(homeDirectory)/Applications/Codex.app/Contents/Resources/codex",
                "\(homeDirectory)/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
                "\(homeDirectory)/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "\(homeDirectory)/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "\(homeDirectory)/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            ]
        case .agy:
            // Prefer the real binary over ~/.local/bin/agy wrapper (which forces YOLO flags).
            cliPaths = [
                "\(homeDirectory)/.gemini/bin/agy",
                "\(homeDirectory)/.local/bin/agy",
                "/opt/homebrew/bin/agy",
                "/usr/local/bin/agy",
            ]
            appPaths = [
                "/Applications/Antigravity.app/Contents/Resources/bin/agy",
                "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
                "\(homeDirectory)/Applications/Antigravity.app/Contents/Resources/bin/agy",
                "\(homeDirectory)/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
            ]
        case .off, .auto:
            return []
        }

        var candidates = cliPaths
        if let envPath, !envPath.isEmpty {
            for dir in envPath.split(separator: ":").map(String.init) where !dir.isEmpty {
                candidates.append("\(dir)/\(name)")
            }
        }
        candidates += appPaths

        var seen = Set<String>()
        return candidates.filter { seen.insert($0).inserted }
    }

    public static func resolveExecutable(
        for backend: AgentBackend,
        customPath: String? = nil,
        homeDirectory: String = NSHomeDirectory(),
        envPath: String? = ProcessInfo.processInfo.environment["PATH"],
        listDirectory: (String) -> [String] = { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] },
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> String? {
        if let customPath = customPath?.trimmingCharacters(in: .whitespacesAndNewlines), !customPath.isEmpty {
            if isExecutable(customPath) { return customPath }
        }
        if let direct = searchPaths(for: backend, homeDirectory: homeDirectory, envPath: envPath).first(where: isExecutable) {
            return direct
        }
        return dynamicBundledPaths(for: backend, homeDirectory: homeDirectory, listDirectory: listDirectory)
            .first(where: isExecutable)
    }

    /// Scans versioned desktop-app helper directories (such as Claude Desktop's `claude-code`
    /// cache and standalone version stores) newest-version-first.
    public static func dynamicBundledPaths(
        for backend: AgentBackend,
        homeDirectory: String,
        listDirectory: (String) -> [String]
    ) -> [String] {
        guard backend == .claude else { return [] }
        var paths: [String] = []

        let claudeCodeDir = "\(homeDirectory)/Library/Application Support/Claude/claude-code"
        let versions = listDirectory(claudeCodeDir)
            .filter { !$0.hasPrefix(".") }
            .sorted(by: compareVersionsDescending)
        for version in versions {
            let vDir = "\(claudeCodeDir)/\(version)"
            paths.append("\(vDir)/claude")
            paths.append("\(vDir)/claude.app/Contents/MacOS/claude")
            let children = listDirectory(vDir)
                .filter { !$0.hasPrefix(".") }
                .sorted(by: compareVersionsDescending)
            for child in children {
                paths.append("\(vDir)/\(child)/claude.app/Contents/MacOS/claude")
                paths.append("\(vDir)/\(child)/claude")
            }
        }

        let versionsDir = "\(homeDirectory)/.local/share/claude/versions"
        let versionFiles = listDirectory(versionsDir)
            .filter { !$0.hasPrefix(".") && !$0.hasSuffix(".part") && !$0.hasSuffix(".tmp") }
            .sorted(by: compareVersionsDescending)
        for entry in versionFiles {
            paths.append("\(versionsDir)/\(entry)")
        }
        return paths
    }

    /// Human-readable origin badge for a discovered executable path.
    public static func sourceLabel(for executablePath: String) -> String {
        if executablePath.contains("/ChatGPT.app/") { return "ChatGPT.app" }
        if executablePath.contains("/Codex.app/") { return "Codex.app" }
        if executablePath.contains("/Application Support/Claude/") || executablePath.contains("/Claude.app/") {
            return "Claude.app"
        }
        if executablePath.contains("/Antigravity.app/") { return "Antigravity.app" }
        return "CLI"
    }

    private static func compareVersionsDescending(_ lhs: String, _ rhs: String) -> Bool {
        let a = lhs.split(separator: ".").map(String.init)
        let b = rhs.split(separator: ".").map(String.init)
        for i in 0..<max(a.count, b.count) {
            let sa = i < a.count ? a[i] : "0"
            let sb = i < b.count ? b[i] : "0"
            if let na = Int(sa), let nb = Int(sb) {
                if na != nb { return na > nb }
            } else if sa != sb {
                return sa.localizedStandardCompare(sb) == .orderedDescending
            }
        }
        return a.count > b.count
    }

    /// Augmented `PATH` passed to spawned CLI processes so Node/Homebrew helpers resolve cleanly
    /// even when `launchd` starts the IME with only `/usr/bin:/bin:/usr/sbin:/sbin`.
    public static func augmentedPath(homeDirectory: String, existingPath: String?) -> String {
        let preferred = [
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "\(homeDirectory)/.local/bin",
            "\(homeDirectory)/.gemini/bin",
        ]
        let existing = (existingPath ?? "/usr/bin:/bin:/usr/sbin:/sbin")
            .split(separator: ":")
            .map(String.init)
            .filter { !$0.isEmpty }
        var seen = Set<String>()
        return (preferred + existing).filter { seen.insert($0).inserted }.joined(separator: ":")
    }

    public static func pickAutoBackend(
        available: [AgentBackend: String],
        priority: [AgentBackend] = AgentBackend.cliBackends
    ) -> (AgentBackend, String)? {
        for backend in priority {
            if let path = available[backend] { return (backend, path) }
        }
        return nil
    }

    /// Builds a fast, read-only, non-interactive command specification for `backend`.
    public static func buildCommand(
        backend: AgentBackend,
        executablePath: String,
        instructions: String,
        transcript: String,
        workingDirectory: String,
        outputFilePath: String? = nil,
        modelOverride: String? = nil,
        timeoutSeconds: Int = 20
    ) -> AgentCommandSpec? {
        let userMessage = RefinePrompt.userMessage(for: transcript)
        let model = modelOverride?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveModel = (model?.isEmpty == false) ? model : nil

        switch backend {
        case .claude:
            // Do NOT pass --bare: it disables Keychain / Claude.ai OAuth auth.
            var args = [
                "-p",
                "--output-format", "text",
                "--no-session-persistence",
                "--disable-slash-commands",
                "--tools", "",
                "--strict-mcp-config",
                "--effort", "low",
                "--system-prompt", instructions,
            ]
            if let effectiveModel { args += ["--model", effectiveModel] }
            return AgentCommandSpec(executablePath: executablePath, arguments: args, stdin: userMessage)

        case .codex:
            var args = [
                "exec",
                "--ephemeral",
                "--skip-git-repo-check",
                "--sandbox", "read-only",
                "--color", "never",
                "--ignore-user-config",
                "--ignore-rules",
                "-C", workingDirectory,
                "-c", "approval_policy=\"never\"",
                "-c", "model_reasoning_effort=\"low\"",
            ]
            if let outputFilePath { args += ["-o", outputFilePath] }
            if let effectiveModel { args += ["-m", effectiveModel] }
            args.append("-")
            let combinedPrompt = "\(instructions)\n\n\(userMessage)"
            return AgentCommandSpec(
                executablePath: executablePath,
                arguments: args,
                stdin: combinedPrompt,
                outputFilePath: outputFilePath)

        case .agy:
            var args = [
                "--output-format", "text",
                "--disable-slash-commands",
                "--sandbox",
                "--print-timeout", "\(max(1, timeoutSeconds))s",
            ]
            if let effectiveModel { args += ["--model", effectiveModel] }
            let combinedPrompt = "\(instructions)\n\n\(userMessage)"
            args += ["-p", combinedPrompt]
            return AgentCommandSpec(
                executablePath: executablePath,
                arguments: args,
                stdin: nil,
                environmentOverrides: ["AGY_SAFE": "1"])

        case .off, .auto:
            return nil
        }
    }

    /// Selects a fast low-latency model from `agy models` output (`<id>\t<display name>`),
    /// skipping empty entries and orchestrator meta-models.
    public static func pickFastAgyModel(from modelsOutput: String) -> String? {
        let ids = modelsOutput
            .split(whereSeparator: \.isNewline)
            .compactMap { line -> String? in
                guard let tab = line.firstIndex(of: "\t") else { return nil }
                let id = line[..<tab].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !id.isEmpty, !id.lowercased().contains("orchestrator") else { return nil }
                return id
            }
        let matchers: [(String) -> Bool] = [
            { let l = $0.lowercased(); return l.contains("carbon") && l.contains("low") },
            { $0.lowercased().contains("flash") },
            { let l = $0.lowercased(); return l.contains("hydrogen") && l.contains("low") },
            { let l = $0.lowercased(); return l.contains("neon") && l.contains("low") },
            { $0.lowercased().hasSuffix("-low") },
        ]
        for matches in matchers {
            if let hit = ids.first(where: matches) { return hit }
        }
        return nil
    }
}
