import CadenceCore
import Cocoa

/// Headless check of the menu bar menu, HUD, and candidate panel in a real NSApplication.
/// User preferences are restored afterwards. Run with `Cadence --selftest-ui`.
enum UISelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
            if !ok { failures += 1 }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let defaults = UserDefaults.standard
        let keys = [
            VoiceSettings.localeKey,
            VoiceSettings.pushToTalkKeyKey,
            VoiceSettings.speechEngineKey,
            VoiceSettings.refinementEngineKey,
            VoiceSettings.mlxModelKey,
            VoiceSettings.mlxOffloadedKey,
            VoiceSettings.mlxIdleUnloadMinutesKey,
            VoiceSettings.mlxCrashesKey,
            VoiceSettings.mlxDisabledByCrashKey,
            VoiceSettings.agentBackendKey,
            VoiceSettings.refineModeKey,
            VoiceSettings.modeSwitchKeyKey,
            VoiceSettings.modeMemoryPolicyKey,
            VoiceSettings.chinesePunctuationKey,
            VoiceSettings.autoSpaceCNENKey,
            VoiceSettings.fuzzyPinyinKey,
            VoiceSettings.pinyinPredictionKey,
            KeyboardLayout.englishKey,
        ]
        let saved = keys.map { defaults.object(forKey: $0) }
        defer { zip(keys, saved).forEach { defaults.set($1, forKey: $0) } }
        keys.forEach { defaults.removeObject(forKey: $0) }

        // MARK: SpeechEngine policy (Apple native only, no Whisper)
        check(
            "SpeechEngine only contains Apple native engines",
            VoiceSettings.SpeechEngine.allCases == [.dictation, .apple],
            VoiceSettings.SpeechEngine.allCases.map(\.rawValue).joined(separator: ", "))
        check("SpeechEngine defaults to Apple Dictation", VoiceSettings.speechEngine == .dictation)

        // MARK: menu
        let status = StatusMenu()
        status.install()
        check("status item has an icon", status.statusItem.button?.image != nil)
        status.menuNeedsUpdate(status.menu)
        let titles = status.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        print("      menu: \(titles.joined(separator: " | "))")

        for expected in [
            "Ready · English",
            "Open Custom Vocabulary…",
            "Push-to-Talk Key",
            "Speech Language",
            "Speech Engine",
            "Refinement Engine",
            "Refine Mode",
            "Local MLX Model",
            "Unload MLX When Idle",
            "Auto-Downgrade Under Memory Pressure",
            "External CLI Backend",
            "Switch Mode (English / 中文)",
            "Language Switch Key",
            "Input Mode Memory",
            "Chinese Mode Punctuation",
            "Auto-Space Between CN & EN",
            "Next-Word Predictions",
            "Fuzzy Pinyin (zh/z, en/eng)",
            "English Keyboard Layout",
            "Open Rime Folder",
            "Redeploy Rime",
            "About Cadence",
            "Quit Cadence",
        ] {
            check("menu has \"\(expected)\"", titles.contains(expected))
        }

        check("menu has no Whisper entry", !titles.contains { $0.localizedCaseInsensitiveContains("whisper") })
        check("menu has a microphone entry", titles.contains { $0.hasPrefix("Microphone:") })
        check("menu has a speech data entry", titles.contains { $0.hasPrefix("Speech Data:") })
        check("menu has a CLI agents status entry", titles.contains { $0.hasPrefix("CLI Agents:") })
        check("menu has a Local MLX Model subtitle", status.menu.items.first { $0.title == "Local MLX Model" }?.subtitle != nil)

        let headers = status.menu.items.filter(\.isSectionHeader).map(\.title)
        check(
            "menu is grouped into Cadence sections",
            headers == ["Setup", "Speech Recognition", "Text Refinement", "Bilingual Typing"],
            headers.joined(separator: ", "))
        check("submenu entries are enabled", status.menu.items.filter { $0.submenu != nil }.allSatisfy(\.isEnabled))
        check("Redeploy is off until Rime is running", status.menu.items.first { $0.title == "Redeploy Rime" }?.isEnabled == false)

        func item(_ title: String) -> NSMenuItem? { status.menu.items.first { $0.title == title } }
        func click(_ item: NSMenuItem?) {
            guard let item, let action = item.action else { return }
            NSApp.sendAction(action, to: item.target, from: item)
        }

        // Refinement engine, MLX idle unload, CLI backend, and refine mode selections.
        check("refinement engine defaults to Local MLX", VoiceSettings.refinementEngine == .localMLX)
        click(item("Refinement Engine")?.submenu?.items.first { $0.representedObject as? String == RefinementEngine.externalCLI.rawValue })
        check("choosing External CLI saves refinement engine", VoiceSettings.refinementEngine == .externalCLI)

        check("MLX idle unload defaults to 5 minutes", VoiceSettings.mlxIdleUnloadMinutes == 5)
        click(item("Unload MLX When Idle")?.submenu?.items.first { $0.representedObject as? String == "15" })
        check("choosing 15 min idle unload saves setting", VoiceSettings.mlxIdleUnloadMinutes == 15)

        check("agent backend defaults to Auto", VoiceSettings.agentBackend == .auto)
        click(item("External CLI Backend")?.submenu?.items.first { $0.representedObject as? String == AgentBackend.claude.rawValue })
        check("choosing Claude saves backend", VoiceSettings.agentBackend == .claude)

        click(item("Refine Mode")?.submenu?.items.first { $0.representedObject as? String == RefineMode.correct.rawValue })
        check("choosing Fix Typos saves refine mode", VoiceSettings.refineMode == .correct)

        // Language & PTT key selections.
        check("language starts on Auto-Detect", VoiceSettings.localeIdentifier == VoiceSettings.autoDetect)
        click(item("Speech Language")?.submenu?.items.first { $0.title == "English (US)" })
        check("choosing language saves it", VoiceSettings.localeIdentifier == "en-US")

        click(item("Push-to-Talk Key")?.submenu?.items.first { $0.title == "Right Control" })
        check("choosing PTT key saves it", VoiceSettings.pushToTalkKey == .rightControl)

        // Bilingual typing settings.
        click(item("Language Switch Key")?.submenu?.items.first { $0.representedObject as? String == ModeSwitchKey.leftShiftTap.rawValue })
        check("choosing Left Shift tap saves mode switch key", VoiceSettings.modeSwitchKey == .leftShiftTap)

        click(item("Input Mode Memory")?.submenu?.items.first { $0.representedObject as? String == ModeMemoryPolicy.global.rawValue })
        check("choosing Keep Global Mode saves policy", VoiceSettings.modeMemoryPolicy == .global)

        click(item("Chinese Mode Punctuation")?.submenu?.items.first { $0.representedObject as? String == ChinesePunctuationStyle.chinese.rawValue })
        check("choosing Chinese punctuation saves style", VoiceSettings.chinesePunctuation == .chinese)

        check("auto-space starts off", !VoiceSettings.autoSpaceCNEN)
        click(item("Auto-Space Between CN & EN"))
        check("clicking auto-space turns it on", VoiceSettings.autoSpaceCNEN)

        check("next-word predictions start on", VoiceSettings.pinyinPrediction)
        click(item("Next-Word Predictions"))
        check("clicking next-word predictions turns them off", !VoiceSettings.pinyinPrediction)

        check("fuzzy pinyin starts off", !VoiceSettings.fuzzyPinyin)
        click(item("Fuzzy Pinyin (zh/z, en/eng)"))
        check("clicking fuzzy pinyin turns it on", VoiceSettings.fuzzyPinyin)

        // English layout fallback.
        check("English defaults to ABC", KeyboardLayout.english == KeyboardLayout.pinyinBase, KeyboardLayout.english)
        KeyboardLayout.setEnglish("com.example.not-enabled")
        check("unavailable layout falls back to ABC", KeyboardLayout.english == KeyboardLayout.pinyinBase)

        // MARK: icon follows voice phase & input mode
        InputStatus.mode = .chinese
        status.menuNeedsUpdate(status.menu)
        check("menu header reflects Chinese mode", status.menu.items.first?.title == "Ready · 中文 (Pinyin)")
        InputStatus.mode = .english

        VoiceStatus.phase = .listening
        check("listening tints icon red", status.statusItem.button?.contentTintColor == .systemRed)
        status.menuNeedsUpdate(status.menu)
        check("menu says Listening…", status.menu.items.first?.title == "Listening…")
        VoiceStatus.phase = .refining("MLX")
        status.menuNeedsUpdate(status.menu)
        check("menu says Refining with MLX…", status.menu.items.first?.title == "Refining with MLX…")
        VoiceStatus.phase = .refining("Claude")
        status.menuNeedsUpdate(status.menu)
        check("menu says Refining with Claude…", status.menu.items.first?.title == "Refining with Claude…")
        VoiceStatus.phase = .idle
        check("idle clears tint", status.statusItem.button?.contentTintColor == nil)

        // MARK: HUD states
        let caret = NSRect(x: 300, y: 400, width: 2, height: 18)
        VoiceHUD.shared.show(.listening, anchor: caret)
        let listening = VoiceHUD.shared.frame
        check("HUD shows while listening", VoiceHUD.shared.isVisible, "\(Int(listening.width))x\(Int(listening.height))")
        check("HUD is a compact pill", listening.height == 28 && (80...160).contains(listening.width))
        check("HUD sits below caret", listening.maxY <= caret.minY)
        check("HUD uses two layers of clear Liquid Glass", VoiceHUD.shared.usesGlass)
        VoiceHUD.shared.setLevel(0.8)

        VoiceHUD.shared.show(.refining("MLX"), anchor: caret)
        check("HUD shows Refining · MLX state", VoiceHUD.shared.isVisible && VoiceHUD.shared.labelText == "Refining · MLX")

        VoiceHUD.shared.show(.refining("Claude"), anchor: caret)
        check("HUD shows Refining · Claude state", VoiceHUD.shared.isVisible && VoiceHUD.shared.labelText == "Refining · Claude")

        VoiceHUD.shared.hide()
        check("HUD hides when idle", !VoiceHUD.shared.isVisible)

        // MARK: candidate bar + page badge
        let rows = ["你好", "你还好吗", "拟好"].enumerated().map { CandidateRow(label: "\($0 + 1)", text: $1, comment: "") }
        CandidatePanel.shared.present(rows: rows, highlighted: 1, pageInfo: (pageNo: 1, isLastPage: false), anchor: caret, onPick: { _ in })
        check("candidate bar shows", CandidatePanel.shared.isVisible)
        check("highlight is blue glass holding its own text", CandidatePanel.shared.highlightIsGlassHoldingText)
        check("page badge shows ‹ 2 ›", CandidatePanel.shared.pageBadgeText == "‹ 2 ›")
        CandidatePanel.shared.presentTip(InputMode.chinese.announcement, anchor: caret)
        check("tip has no highlight or page badge", !CandidatePanel.shared.highlightIsGlassHoldingText && CandidatePanel.shared.pageBadgeText == nil)
        CandidatePanel.shared.hide()

        print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }
}
