import Testing
import CadenceCore

@Suite struct AgentCLITests {
    @Test func testSearchPathsOrderPrefersExpectedLocations() {
        let home = "/Users/tester"
        let claude = AgentCLI.searchPaths(for: .claude, homeDirectory: home, envPath: "/custom/bin")
        #expect(claude == [
                "/Users/tester/.local/bin/claude",
                "/opt/homebrew/bin/claude",
                "/usr/local/bin/claude",
                "/Users/tester/.npm-global/bin/claude",
                "/custom/bin/claude",
                "/Applications/Claude.app/Contents/Resources/claude",
                "/Users/tester/Applications/Claude.app/Contents/Resources/claude",
            ])

        let codex = AgentCLI.searchPaths(for: .codex, homeDirectory: home, envPath: "/opt/homebrew/bin")
        #expect(codex == [
                "/opt/homebrew/bin/codex",
                "/usr/local/bin/codex",
                "/Users/tester/.local/bin/codex",
                "/Users/tester/.npm-global/bin/codex",
                "/Applications/Codex.app/Contents/Resources/codex",
                "/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
                "/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "/Users/tester/Applications/Codex.app/Contents/Resources/codex",
                "/Users/tester/Applications/Codex.app/Contents/Resources/codex-cli/bin/codex",
                "/Users/tester/Applications/Codex.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
                "/Users/tester/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "/Users/tester/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            ])

        let agy = AgentCLI.searchPaths(for: .agy, homeDirectory: home, envPath: nil)
        #expect(agy == [
                "/Users/tester/.gemini/bin/agy",
                "/Users/tester/.local/bin/agy",
                "/opt/homebrew/bin/agy",
                "/usr/local/bin/agy",
                "/Applications/Antigravity.app/Contents/Resources/bin/agy",
                "/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
                "/Users/tester/Applications/Antigravity.app/Contents/Resources/bin/agy",
                "/Users/tester/Applications/Antigravity.app/Contents/Resources/app/bin/agy",
            ])
    }

    @Test func testResolveExecutablePrefersValidCustomPathThenFallbacks() {
        let found = AgentCLI.resolveExecutable(
            for: .claude,
            customPath: "/missing/claude",
            homeDirectory: "/Users/tester",
            envPath: "/extra/bin",
            listDirectory: { _ in [] },
            isExecutable: { $0 == "/extra/bin/claude" })
        #expect(found == "/extra/bin/claude")

        let custom = AgentCLI.resolveExecutable(
            for: .codex,
            customPath: "/custom/codex",
            homeDirectory: "/Users/tester",
            envPath: nil,
            listDirectory: { _ in [] },
            isExecutable: { $0 == "/custom/codex" || $0 == "/opt/homebrew/bin/codex" })
        #expect(custom == "/custom/codex")
    }

    @Test func testResolveCodexFallsBackToDesktopAppBundles() {
        let codexAppPath = "/Applications/Codex.app/Contents/Resources/codex"
        let chatGPTAppPath = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex"

        let resolvedCodexApp = AgentCLI.resolveExecutable(
            for: .codex,
            homeDirectory: "/Users/tester",
            envPath: nil,
            listDirectory: { _ in [] },
            isExecutable: { $0 == codexAppPath || $0 == chatGPTAppPath })
        #expect(resolvedCodexApp == codexAppPath)

        let resolvedChatGPT = AgentCLI.resolveExecutable(
            for: .codex,
            homeDirectory: "/Users/tester",
            envPath: nil,
            listDirectory: { _ in [] },
            isExecutable: { $0 == chatGPTAppPath })
        #expect(resolvedChatGPT == chatGPTAppPath)
    }

    @Test func testResolveClaudeDiscoversLatestBundledClaudeDesktopVersion() {
        let home = "/Users/tester"
        let base = "\(home)/Library/Application Support/Claude/claude-code"
        let latest = "\(base)/2.1.334/0a42002829ef/claude.app/Contents/MacOS/claude"
        let older = "\(base)/2.1.40/deadbeef/claude.app/Contents/MacOS/claude"
        let oldest = "\(base)/2.1.9/1111/claude.app/Contents/MacOS/claude"
        let versionStoreFallback = "\(home)/.local/share/claude/versions/2.2.0"

        let resolvedBundled = AgentCLI.resolveExecutable(
            for: .claude,
            homeDirectory: home,
            envPath: nil,
            listDirectory: { dir in
                switch dir {
                case base: return ["2.1.9", "2.1.40", "2.1.334", ".DS_Store"]
                case "\(base)/2.1.334": return ["0a42002829ef"]
                case "\(base)/2.1.40": return ["deadbeef"]
                case "\(base)/2.1.9": return ["1111"]
                default: return []
                }
            },
            isExecutable: { [latest, older, oldest, versionStoreFallback].contains($0) })
        #expect(resolvedBundled == latest)

        let resolvedFallback = AgentCLI.resolveExecutable(
            for: .claude,
            homeDirectory: home,
            envPath: nil,
            listDirectory: { dir in
                if dir == "\(home)/.local/share/claude/versions" {
                    return ["2.1.99", "2.2.0", "2.2.1.part"]
                }
                return []
            },
            isExecutable: { $0 == versionStoreFallback || $0 == "\(home)/.local/share/claude/versions/2.1.99" })
        #expect(resolvedFallback == versionStoreFallback)
    }

    @Test func testSourceLabels() {
        #expect(AgentCLI.sourceLabel(for: "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex") == "ChatGPT.app")
        #expect(AgentCLI.sourceLabel(for: "/Applications/Codex.app/Contents/Resources/codex") == "Codex.app")
        #expect(AgentCLI.sourceLabel(for: "/Users/tester/Library/Application Support/Claude/claude-code/2.1.334/abc/claude.app/Contents/MacOS/claude") == "Claude.app")
        #expect(AgentCLI.sourceLabel(for: "/Applications/Claude.app/Contents/Resources/claude") == "Claude.app")
        #expect(AgentCLI.sourceLabel(for: "/Applications/Antigravity.app/Contents/Resources/app/bin/agy") == "Antigravity.app")
        #expect(AgentCLI.sourceLabel(for: "/Users/tester/.local/bin/claude") == "CLI")
    }

    @Test func testAugmentedPathPrependsToolDirsWithoutDuplicates() {
        let path = AgentCLI.augmentedPath(
            homeDirectory: "/Users/tester",
            existingPath: "/usr/bin:/opt/homebrew/bin:/bin")
        #expect(path == "/opt/homebrew/bin:/usr/local/bin:/Users/tester/.local/bin:/Users/tester/.gemini/bin:/usr/bin:/bin")
    }

    @Test func testAutoBackendPriorityOrder() {
        let all: [AgentBackend: String] = [
            .agy: "/Users/tester/.gemini/bin/agy",
            .codex: "/opt/homebrew/bin/codex",
            .claude: "/Users/tester/.local/bin/claude",
        ]
        #expect(AgentCLI.pickAutoBackend(available: all)?.0 == .claude)
        #expect(AgentCLI.pickAutoBackend(available: [.codex: "/opt/homebrew/bin/codex", .agy: "/agy"])?.0 == .codex)
        #expect(AgentCLI.pickAutoBackend(available: [.agy: "/agy"])?.0 == .agy)
        #expect(AgentCLI.pickAutoBackend(available: [:]) == nil)
    }

    @Test func testBuildClaudeCommand() {
        let spec = AgentCLI.buildCommand(
            backend: .claude,
            executablePath: "/Users/tester/.local/bin/claude",
            instructions: "SYSTEM",
            transcript: "hello um world",
            workingDirectory: "/tmp/empty",
            modelOverride: "sonnet")!
        #expect(spec.executablePath == "/Users/tester/.local/bin/claude")
        #expect(spec.arguments.contains("-p"))
        #expect(spec.arguments.contains("--no-session-persistence"))
        #expect(spec.arguments.contains("--disable-slash-commands"))
        #expect(!(spec.arguments.contains("--bare")))
        #expect(spec.arguments.contains("--system-prompt"))
        #expect(spec.arguments.contains("SYSTEM"))
        #expect(spec.arguments.contains("--model"))
        #expect(spec.arguments.contains("sonnet"))
        #expect(spec.stdin == "<transcript>\nhello um world\n</transcript>")
        #expect(spec.outputFilePath == nil)
    }

    @Test func testBuildCodexCommand() {
        let spec = AgentCLI.buildCommand(
            backend: .codex,
            executablePath: "/opt/homebrew/bin/codex",
            instructions: "SYSTEM",
            transcript: "hello world",
            workingDirectory: "/tmp/empty",
            outputFilePath: "/tmp/out.txt",
            modelOverride: "gpt-5.4")!
        #expect(spec.arguments.first == "exec")
        #expect(spec.arguments.contains("--ephemeral"))
        #expect(spec.arguments.contains("--ignore-user-config"))
        #expect(spec.arguments.contains("approval_policy=\"never\""))
        #expect(spec.arguments.contains("--sandbox"))
        #expect(spec.arguments.contains("read-only"))
        #expect(spec.arguments.contains("-o"))
        #expect(spec.arguments.contains("/tmp/out.txt"))
        #expect(spec.arguments.contains("-m"))
        #expect(spec.arguments.contains("gpt-5.4"))
        #expect(spec.arguments.last == "-")
        #expect(spec.outputFilePath == "/tmp/out.txt")
        #expect(spec.stdin?.contains("SYSTEM") == true)
        #expect(spec.stdin?.contains("<transcript>\nhello world\n</transcript>") == true)
    }

    @Test func testBuildAgyCommandSetsSafeEnv() {
        let spec = AgentCLI.buildCommand(
            backend: .agy,
            executablePath: "/Users/tester/.gemini/bin/agy",
            instructions: "SYSTEM",
            transcript: "测试一下",
            workingDirectory: "/tmp/empty",
            modelOverride: "gemini-4-carbon-low",
            timeoutSeconds: 15)!
        #expect(spec.environmentOverrides["AGY_SAFE"] == "1")
        #expect(!spec.arguments.contains("--effort"))
        #expect(spec.arguments.contains("-p"))
        #expect(spec.arguments.contains("--sandbox"))
        #expect(spec.arguments.contains("--disable-slash-commands"))
        #expect(spec.arguments.contains("--model"))
        #expect(spec.arguments.contains("gemini-4-carbon-low"))
        #expect(spec.arguments.contains("15s"))
        #expect(spec.stdin == nil)
        #expect(spec.arguments.last?.contains("<transcript>\n测试一下\n</transcript>") == true)
    }

    @Test func testPickFastAgyModel() {
        let sample = """
            Fetching available models...
            gemini-4-neon-high\tGemini 4 Neon (High)
            gemini-4-carbon-medium\tGemini 4 Carbon (Medium)
            gemini-4-carbon-low\tGemini 4 Carbon (Low)
            gemini-pro-orchestrator-neon\tOrchestrator (Neon)
            """
        #expect(AgentCLI.pickFastAgyModel(from: sample) == "gemini-4-carbon-low")

        let fallback = """
            gemini-pro-orchestrator-low\tOrchestrator (Low)
            gemini-4-neon-low\tGemini 4 Neon (Low)
            """
        #expect(AgentCLI.pickFastAgyModel(from: fallback) == "gemini-4-neon-low")
        #expect(AgentCLI.pickFastAgyModel(from: "Fetching available models...\n") == nil)
    }
}
