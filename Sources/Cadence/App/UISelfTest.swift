import CadenceCore
import Cocoa

/// Headless check of the menu bar menu, Settings window, HUD, and candidate panel in a real NSApplication.
/// User preferences are restored afterwards. Run with `Cadence --selftest-ui` or `--screenshot-ui <dir>`.
@MainActor
enum UISelfTest {
    private static let preferenceKeys: [String] = [
        VoiceSettings.localeKey,
        VoiceSettings.pushToTalkKeyKey,
        VoiceSettings.triggerModeKey,
        VoiceSettings.autoDowngradeKey,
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
        VoiceSettings.showMenuBarIconKey,
        VoiceSettings.automaticallyCheckForUpdatesKey,
        VoiceSettings.automaticallyInstallUpdatesKey,
        KeyboardLayout.englishKey,
    ]

    nonisolated static func run() -> Int32 {
        MainActor.assumeIsolated { runOnMain() }
    }

    private static func runOnMain() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool, _ detail: String = "") {
            print("\(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : "  (\(detail))")")
            if !ok { failures += 1 }
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let defaults = UserDefaults.standard
        let saved = preferenceKeys.map { defaults.object(forKey: $0) }
        defer {
            zip(preferenceKeys, saved).forEach { key, value in
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            SettingsStore.shared.reloadFromDefaults()
            SettingsWindowController.shared.setAppearance(nil)
            SettingsWindowController.shared.close()
            CandidatePanel.shared.setAppearance(nil)
            CandidatePanel.shared.hide()
            VoiceHUD.shared.setAppearance(nil)
            VoiceHUD.shared.hide()
            InputStatus.mode = .english
            VoiceStatus.phase = .idle
        }
        preferenceKeys.forEach { defaults.removeObject(forKey: $0) }

        // MARK: Localized Bundle Names (prevents literal "CFBundleName" in macOS Input Sources / Settings)
        let locBundleName = Bundle.main.localizedString(forKey: "CFBundleName", value: nil, table: "InfoPlist")
        let locDisplayName = Bundle.main.localizedString(forKey: "CFBundleDisplayName", value: nil, table: "InfoPlist")
        check("InfoPlist.strings defines CFBundleName as Cadence", locBundleName == "Cadence", locBundleName)
        check("InfoPlist.strings defines CFBundleDisplayName as Cadence", locDisplayName == "Cadence", locDisplayName)

        // MARK: Native Input Source Menu (Zero extra tray icon by default)
        check("extra menu bar tray icon defaults to off", !VoiceSettings.showMenuBarIcon)
        let inputMenuReady = CadenceInputController.buildInputSourceMenu(
            mode: .english, microphoneStatus: .allowed, target: nil)
        let inputTitles = inputMenuReady.items.filter { !$0.isSeparatorItem }.map(\.title)
        print("      input source menu (ready): \(inputTitles.joined(separator: " | "))")
        check("input source menu is flat (no submenus)", inputMenuReady.items.allSatisfy { $0.submenu == nil })
        check(
            "input source menu puts Cadence Settings… first with attributedTitle and icon",
            inputMenuReady.items.first?.title == "Cadence Settings…"
                && inputMenuReady.items.first?.attributedTitle != nil
                && inputMenuReady.items.first?.image != nil)
        check(
            "input source menu separates Cadence Settings… from items below",
            inputMenuReady.items.count > 1 && inputMenuReady.items[1].isSeparatorItem)
        check("input source menu has Switch to 中文 (Pinyin)", inputTitles.contains("Switch to 中文 (Pinyin)"))
        check("input source menu has Check for Updates…", inputTitles.contains("Check for Updates…"))
        check("input source menu omits Redeploy Rime", !inputTitles.contains { $0.contains("Redeploy") })
        check("input source menu omits About Cadence", !inputTitles.contains("About Cadence"))
        check("input source menu hides mic prompt when allowed", !inputTitles.contains { $0.contains("Microphone") })

        let inputMenuUpdate = CadenceInputController.buildInputSourceMenu(
            mode: .english, microphoneStatus: .allowed, availableUpdateVersion: "2.1.0", target: nil)
        check(
            "input source menu surfaces available update version",
            inputMenuUpdate.items.map(\.title).contains("Update to Cadence 2.1.0…"))

        let inputMenuDenied = CadenceInputController.buildInputSourceMenu(
            mode: .chinese, microphoneStatus: .denied, target: nil)
        let deniedTitles = inputMenuDenied.items.filter { !$0.isSeparatorItem }.map(\.title)
        check("input source menu flips to Switch to English", deniedTitles.contains("Switch to English"))
        check("input source menu surfaces denied mic item", deniedTitles.contains("Microphone Access Denied…"))

        // MARK: Optional StatusMenu (hidden by default, toggleable on demand)
        let status = StatusMenu()
        status.autoRefreshSpeechData = false
        status.microphoneStatusProvider = { .allowed }
        status.availableUpdateVersionProvider = { nil }
        status.speechDataReady = true
        status.speechDataFailed = false
        status.install()

        check("optional tray icon is hidden by default", !status.isVisible && status.statusItem == nil)
        status.setVisible(true)
        check("enabling tray icon creates status item with icon", status.isVisible && status.statusItem?.button?.image != nil)

        status.menuNeedsUpdate(status.menu)
        let nonSeparatorItems = status.menu.items.filter { !$0.isSeparatorItem }
        let titles = nonSeparatorItems.map(\.title)
        print("      optional tray menu (ready): \(titles.joined(separator: " | "))")

        check("ready menu is minimal (<= 8 items)", nonSeparatorItems.count <= 8, "\(nonSeparatorItems.count) items")
        check("menu has no nested submenus", status.menu.items.allSatisfy { $0.submenu == nil })
        check("menu has no section headers", status.menu.items.allSatisfy { !$0.isSectionHeader })
        check("menu has no Whisper entry", !titles.contains { $0.localizedCaseInsensitiveContains("whisper") })
        check("menu starts with Ready · English", titles.first == "Ready · English")
        check("menu has dynamic Switch to 中文 (Pinyin)", titles.contains("Switch to 中文 (Pinyin)"))
        let settingsItem = status.menu.items.first { $0.title == "Settings…" }
        check("menu has Settings… with ⌘,", settingsItem != nil && settingsItem?.keyEquivalent == ",")
        check("menu has Check for Updates…", titles.contains("Check for Updates…"))
        check("menu has About Cadence", titles.contains("About Cadence"))
        let quitItem = status.menu.items.first { $0.title == "Quit Cadence" }
        check("menu has Quit Cadence with ⌘Q", quitItem != nil && quitItem?.keyEquivalent == "q")
        check(
            "ready menu hides microphone and speech attention items",
            !titles.contains { $0.contains("Microphone") || $0.contains("Speech Data") })

        // Dynamic mode switch title & voice status headers
        InputStatus.mode = .chinese
        status.menuNeedsUpdate(status.menu)
        check("menu header reflects Chinese mode", status.menu.items.first?.title == "Ready · 中文 (Pinyin)")
        check(
            "switch item flips to Switch to English",
            status.menu.items.contains { $0.title == "Switch to English" })
        InputStatus.mode = .english

        VoiceStatus.phase = .listening
        check("listening tints icon red", status.statusItem?.button?.contentTintColor == .systemRed)
        status.menuNeedsUpdate(status.menu)
        check("menu says Listening…", status.menu.items.first?.title == "Listening…")

        VoiceStatus.phase = .refining("MLX")
        status.menuNeedsUpdate(status.menu)
        check("menu says Refining with MLX…", status.menu.items.first?.title == "Refining with MLX…")

        VoiceStatus.phase = .refining("Claude")
        status.menuNeedsUpdate(status.menu)
        check("menu says Refining with Claude…", status.menu.items.first?.title == "Refining with Claude…")

        VoiceStatus.phase = .idle
        check("idle clears tint", status.statusItem?.button?.contentTintColor == nil)

        // Conditional attention items when action is needed
        status.microphoneStatusProvider = { .denied }
        status.speechDataReady = false
        status.menuNeedsUpdate(status.menu)
        let attentionItems = status.menu.items.filter { !$0.isSeparatorItem }
        let attentionTitles = attentionItems.map(\.title)
        check(
            "denied mic appears as conditional attention item",
            attentionTitles.contains("Microphone Access Denied…"))
        check(
            "missing speech data appears as conditional attention item",
            attentionTitles.contains("Download Speech Data…"))
        check(
            "menu with attention items still stays compact (<= 8 items)",
            attentionItems.count <= 8, "\(attentionItems.count) items")

        status.microphoneStatusProvider = { .notDetermined }
        status.speechDataReady = true
        status.speechDataFailed = true
        status.menuNeedsUpdate(status.menu)
        let retryTitles = status.menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        check("notDetermined mic prompts Allow Microphone Access…", retryTitles.contains("Allow Microphone Access…"))
        check("failed speech data shows retry item", retryTitles.contains("Speech Data Download Failed"))

        status.setVisible(false)
        check("disabling tray icon removes status item cleanly", !status.isVisible && status.statusItem == nil)

        // MARK: Live MLX Bridge Sanity
        let liveBridge = LiveMLXSettingsBridge()
        check(
            "live bridge exposes exact LocalMLXModel catalog",
            liveBridge.models.map(\.id) == LocalMLXModel.allCases.map(\.id)
                && liveBridge.models.map(\.id) == ["nanbeige4.3-3b"],
            liveBridge.models.map(\.id).joined(separator: ", "))
        check("live bridge defaults to nanbeige4.3-3b", liveBridge.selectedModelID == LocalMLXModel.defaultModel.id)

        // MARK: Native Settings Window & Store
        let bridge = PreviewMLXSettingsBridge()
        let updateSuiteName = "CadenceUISelfTestUpdate-\(UUID().uuidString)"
        let updateDefaults = UserDefaults(suiteName: updateSuiteName)!
        defer { UserDefaults().removePersistentDomain(forName: updateSuiteName) }
        let testUpdateStore = UpdateStore(
            currentVersionProvider: { "2.0.2" },
            defaults: updateDefaults,
            isDebugBuild: false,
            relaunchHandler: { _ in },
            terminateHandler: {},
            promptHandler: { _ in })
        testUpdateStore.setPreviewState(.upToDate(checkedAt: Date()), lastCheckedAt: Date())
        let store = SettingsStore(mlxBridge: bridge, updateStore: testUpdateStore)
        let controller = SettingsWindowController(store: store)
        controller.show(tab: .typing)
        pumpRunLoop(seconds: 0.1)

        check("Settings window opens cleanly", controller.isVisible)
        check("Settings window uses .preference toolbar style", controller.window.toolbarStyle == .preference)
        check("Settings window width is ~540pt", abs(controller.window.contentLayoutRect.width - 540) < 2)
        check("Settings starts on Typing tab", controller.selectedTab == .typing && controller.window.title == "Typing")

        // Typing settings defaults & persistence
        check("fuzzyPinyin defaults to off", !store.fuzzyPinyin)
        check("pinyinPrediction defaults to on", store.pinyinPrediction)
        store.modeSwitchKey = .leftShiftTap
        check("modeSwitchKey persists", VoiceSettings.modeSwitchKey == .leftShiftTap)
        store.modeMemoryPolicy = .global
        check("modeMemoryPolicy persists", VoiceSettings.modeMemoryPolicy == .global)
        store.chinesePunctuation = .chinese
        check("chinesePunctuation persists", VoiceSettings.chinesePunctuation == .chinese)
        store.autoSpaceCNEN = true
        check("autoSpaceCNEN persists", VoiceSettings.autoSpaceCNEN)
        store.fuzzyPinyin = true
        check("fuzzyPinyin persists via VoiceSettings", VoiceSettings.fuzzyPinyin)
        store.pinyinPrediction = false
        check("pinyinPrediction persists via VoiceSettings", !VoiceSettings.pinyinPrediction)

        // English layout fallback
        check("English defaults to ABC", KeyboardLayout.english == KeyboardLayout.pinyinBase, KeyboardLayout.english)
        KeyboardLayout.setEnglish("com.example.not-enabled")
        check("unavailable layout falls back to ABC", KeyboardLayout.english == KeyboardLayout.pinyinBase)

        // Switch to Voice tab
        controller.selectTab(.voice)
        pumpRunLoop(seconds: 0.08)
        check("Voice tab activates cleanly", controller.selectedTab == .voice && controller.window.title == "Voice")
        store.pushToTalkKey = .rightControl
        check("pushToTalkKey persists", VoiceSettings.pushToTalkKey == .rightControl)
        store.triggerMode = .hold
        check("triggerMode persists", VoiceSettings.triggerMode == .hold)
        store.localeIdentifier = "en-US"
        check("localeIdentifier persists", VoiceSettings.localeIdentifier == "en-US")

        // Switch to Refinement tab
        controller.selectTab(.refinement)
        pumpRunLoop(seconds: 0.08)
        check(
            "Refinement tab activates cleanly",
            controller.selectedTab == .refinement && controller.window.title == "Refinement")
        check("refinementEngine defaults to Local MLX", store.refinementEngine == .localMLX)
        check(
            "curated MLX list contains only Nanbeige 4.3 3B",
            store.mlxModels.map(\.id) == ["nanbeige4.3-3b"]
                && store.mlxModels.map(\.id) == LocalMLXModel.allCases.map(\.id),
            store.mlxModels.map(\.id).joined(separator: ", "))

        store.downloadMLXModel("nanbeige4.3-3b")
        check(
            "MLX download marks model on disk & persists selection",
            store.mlxStatus(for: "nanbeige4.3-3b") == .downloaded && VoiceSettings.mlxModel == .nanbeige43_3b)
        store.loadMLXModel("nanbeige4.3-3b")
        check("MLX load marks model loaded", store.mlxStatus(for: "nanbeige4.3-3b") == .loaded)
        store.offloadMLXModel("nanbeige4.3-3b")
        check("MLX offload returns model to on disk", store.mlxStatus(for: "nanbeige4.3-3b") == .downloaded)
        store.removeMLXModel("nanbeige4.3-3b")
        check("MLX remove clears downloaded status", store.mlxStatus(for: "nanbeige4.3-3b") == .notDownloaded)

        store.mlxIdleUnload = .fifteenMinutes
        check("mlxIdleUnload persists via VoiceSettings", VoiceSettings.mlxIdleUnloadMinutes == 15)
        store.unloadUnderMemoryPressure = false
        check("unloadUnderMemoryPressure persists", !VoiceSettings.autoDowngrade)

        store.refinementEngine = .externalCLI
        pumpRunLoop(seconds: 0.05)
        check("refinementEngine persists External CLI", VoiceSettings.refinementEngine == .externalCLI)
        store.externalCLIBackend = .claude
        check("externalCLIBackend persists", VoiceSettings.agentBackend == .claude)
        store.refineMode = .correct
        check("refineMode persists", VoiceSettings.refineMode == .correct)
        store.refinementEngine = .off
        check("refinementEngine persists Off without losing CLI choice", VoiceSettings.refinementEngine == .off && VoiceSettings.agentBackend == .claude)

        // Switch to About & Updates tab
        controller.selectTab(.about)
        pumpRunLoop(seconds: 0.08)
        check("About tab activates cleanly", controller.selectedTab == .about && controller.window.title == "About")
        check("automaticallyCheckForUpdates defaults to true", store.automaticallyCheckForUpdates)
        check("automaticallyInstallUpdates defaults to false", !store.automaticallyInstallUpdates)
        store.automaticallyCheckForUpdates = false
        check("automaticallyCheckForUpdates persists", !VoiceSettings.automaticallyCheckForUpdates)
        store.automaticallyCheckForUpdates = true
        store.automaticallyInstallUpdates = true
        check("automaticallyInstallUpdates persists", VoiceSettings.automaticallyInstallUpdates)

        // Exercise UpdateStore skip & available state transitions
        let fakeRelease = UpdateClient.Release(
            version: "2.1.0",
            download: URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.1.0/Cadence-2.1.0.dmg")!,
            page: URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.1.0")!,
            notes: "- Signed & notarized update")
        testUpdateStore.setPreviewState(.available(fakeRelease), lastCheckedAt: Date())
        pumpRunLoop(seconds: 0.05)
        check("UpdateStore surfaces available release", testUpdateStore.availableRelease?.version == "2.1.0")
        testUpdateStore.skipVersion("2.1.0")
        check("UpdateStore skipVersion clears available release", testUpdateStore.availableRelease == nil && testUpdateStore.skippedVersion == "2.1.0")

        // Light & Dark appearance switch on Settings window
        controller.setAppearance(NSAppearance(named: .aqua))
        pumpRunLoop(seconds: 0.05)
        check("Settings supports Light appearance", controller.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        controller.setAppearance(NSAppearance(named: .darkAqua))
        pumpRunLoop(seconds: 0.05)
        check("Settings supports Dark appearance", controller.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        controller.setAppearance(nil)
        controller.close()
        check("Settings releases SwiftUI contentView on close to save memory", controller.window.contentView == nil)

        // MARK: VoiceHUD (Light & Dark)
        let caret = NSRect(x: 300, y: 400, width: 2, height: 18)
        check("HUD adapts to system appearance by default", VoiceHUD.shared.appearance == nil)
        VoiceHUD.shared.show(.listening, anchor: caret)
        let listening = VoiceHUD.shared.frame
        check("HUD shows while listening", VoiceHUD.shared.isVisible, "\(Int(listening.width))x\(Int(listening.height))")
        check("HUD is a compact pill", listening.height == 28 && (80...160).contains(listening.width))
        check("HUD sits below caret", listening.maxY <= caret.minY)
        check("HUD uses two layers of clear Liquid Glass", VoiceHUD.shared.usesGlass)
        VoiceHUD.shared.setLevel(0.8)

        VoiceHUD.shared.setAppearance(NSAppearance(named: .aqua))
        check("HUD adapts to Light appearance", VoiceHUD.shared.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        VoiceHUD.shared.setAppearance(NSAppearance(named: .darkAqua))
        check("HUD adapts to Dark appearance", VoiceHUD.shared.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        VoiceHUD.shared.setAppearance(nil)

        VoiceHUD.shared.show(.refining("MLX"), anchor: caret)
        check("HUD shows Refining · MLX state", VoiceHUD.shared.isVisible && VoiceHUD.shared.labelText == "Refining · MLX")

        VoiceHUD.shared.show(.refining("Claude"), anchor: caret)
        check("HUD shows Refining · Claude state", VoiceHUD.shared.isVisible && VoiceHUD.shared.labelText == "Refining · Claude")

        VoiceHUD.shared.hide()
        check("HUD hides when idle", !VoiceHUD.shared.isVisible)

        // MARK: CandidatePanel (Light & Dark)
        check("CandidatePanel adapts to system appearance by default", CandidatePanel.shared.appearance == nil)
        let rows = ["你好", "你还好吗", "拟好"].enumerated().map { CandidateRow(label: "\($0 + 1)", text: $1, comment: "") }
        CandidatePanel.shared.present(
            rows: rows, highlighted: 1, pageInfo: (pageNo: 1, isLastPage: false), anchor: caret, onPick: { _ in })
        check("candidate bar shows", CandidatePanel.shared.isVisible)
        check("candidate bar uses clear Liquid Glass", CandidatePanel.shared.usesGlass)
        check("highlight is blue glass holding its own text", CandidatePanel.shared.highlightIsGlassHoldingText)
        check("page badge shows ‹ 2 ›", CandidatePanel.shared.pageBadgeText == "‹ 2 ›")

        CandidatePanel.shared.setAppearance(NSAppearance(named: .aqua))
        check(
            "candidate bar adapts to Light appearance",
            CandidatePanel.shared.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
        CandidatePanel.shared.setAppearance(NSAppearance(named: .darkAqua))
        check(
            "candidate bar adapts to Dark appearance",
            CandidatePanel.shared.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua)
        CandidatePanel.shared.setAppearance(nil)

        CandidatePanel.shared.presentTip(InputMode.chinese.announcement, anchor: caret)
        check(
            "tip has no highlight or page badge",
            !CandidatePanel.shared.highlightIsGlassHoldingText && CandidatePanel.shared.pageBadgeText == nil)
        CandidatePanel.shared.hide()

        print(failures == 0 ? "\nall checks passed" : "\n\(failures) check(s) failed")
        return failures == 0 ? 0 : 1
    }

    // MARK: - Screenshot Rendering (`--screenshot-ui <outputDir>`)

    nonisolated static func captureScreenshots(to outputDir: String) -> Int32 {
        MainActor.assumeIsolated { captureScreenshotsOnMain(to: outputDir) }
    }

    private static func captureScreenshotsOnMain(to outputDir: String) -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)

        let dirURL = URL(fileURLWithPath: outputDir, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            fputs("error: failed to create output directory \(outputDir): \(error.localizedDescription)\n", stderr)
            return 1
        }

        let defaults = UserDefaults.standard
        let saved = preferenceKeys.map { defaults.object(forKey: $0) }
        defer {
            zip(preferenceKeys, saved).forEach { key, value in
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            SettingsStore.shared.reloadFromDefaults()
            CandidatePanel.shared.setAppearance(nil)
            CandidatePanel.shared.hide()
            VoiceHUD.shared.setAppearance(nil)
            VoiceHUD.shared.hide()
        }
        preferenceKeys.forEach { defaults.removeObject(forKey: $0) }

        let light = NSAppearance(named: .aqua)!
        let dark = NSAppearance(named: .darkAqua)!

        let bridge = PreviewMLXSettingsBridge()
        bridge.selectedModelID = "nanbeige4.3-3b"
        bridge.setPreviewStatus(.loaded, for: "nanbeige4.3-3b")

        let updateSuiteName = "CadenceUIScreenshotUpdate-\(UUID().uuidString)"
        let updateDefaults = UserDefaults(suiteName: updateSuiteName)!
        defer { UserDefaults().removePersistentDomain(forName: updateSuiteName) }
        let previewUpdateStore = UpdateStore(
            currentVersionProvider: { "2.0.2" },
            defaults: updateDefaults,
            isDebugBuild: false,
            relaunchHandler: { _ in },
            terminateHandler: {},
            promptHandler: { _ in })
        previewUpdateStore.setPreviewState(.upToDate(checkedAt: Date()), lastCheckedAt: Date())

        let store = SettingsStore(mlxBridge: bridge, updateStore: previewUpdateStore)
        store.microphoneStatus = .allowed
        store.speechDataReady = true
        store.speechDataInstalling = false
        store.speechDataFailed = false
        store.refinementEngine = .localMLX

        let controller = SettingsWindowController(store: store)
        controller.window.setFrameOrigin(NSPoint(x: 120, y: 120))

        var failures = 0
        func save(_ name: String, image: NSImage?) {
            let dest = dirURL.appendingPathComponent(name)
            guard let image, writePNG(image, to: dest) else {
                fputs("FAIL  \(name)\n", stderr)
                failures += 1
                return
            }
            print("SAVED \(dest.path)")
        }

        // 1. Settings - Typing (Light)
        NSApp.activate(ignoringOtherApps: true)
        controller.setAppearance(light)
        controller.selectTab(.typing, animated: false)
        controller.window.makeKeyAndOrderFront(nil)
        pumpRunLoop(seconds: 0.3)
        controller.updateContentHeight(animated: false)
        pumpRunLoop(seconds: 0.1)
        save("settings-typing-light.png", image: captureWindow(controller.window))

        // 2. Settings - Voice (Light)
        controller.selectTab(.voice, animated: false)
        pumpRunLoop(seconds: 0.25)
        controller.updateContentHeight(animated: false)
        pumpRunLoop(seconds: 0.1)
        save("settings-voice-light.png", image: captureWindow(controller.window))

        // 3. Settings - Refinement (Light)
        controller.selectTab(.refinement, animated: false)
        pumpRunLoop(seconds: 0.25)
        controller.updateContentHeight(animated: false)
        pumpRunLoop(seconds: 0.1)
        save("settings-refinement-light.png", image: captureWindow(controller.window))

        // 4. Settings - About & Updates (Light, Up to Date)
        controller.selectTab(.about, animated: false)
        pumpRunLoop(seconds: 0.25)
        controller.updateContentHeight(animated: false)
        pumpRunLoop(seconds: 0.1)
        save("settings-about-light.png", image: captureWindow(controller.window))

        // 5. Settings - About & Updates (Dark, Update Available preview)
        let previewRelease = UpdateClient.Release(
            version: "2.1.0",
            download: URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases/download/v2.1.0/Cadence-2.1.0.dmg")!,
            page: URL(string: "https://github.com/pixelpsyche/Typeless-Rev/releases/tag/v2.1.0")!,
            notes: "- Native auto-updates from GitHub Releases\n- Apple Developer ID signing and notarization\n- Faster Pinyin predictions with lower memory footprint",
            publishedAt: Date())
        previewUpdateStore.setPreviewState(.available(previewRelease), lastCheckedAt: Date())
        controller.setAppearance(dark)
        controller.selectTab(.about, animated: false)
        pumpRunLoop(seconds: 0.25)
        controller.updateContentHeight(animated: false)
        pumpRunLoop(seconds: 0.1)
        save("settings-about-update-dark.png", image: captureWindow(controller.window))

        // 6. Settings - Typing (Dark)
        controller.selectTab(.typing, animated: false)
        pumpRunLoop(seconds: 0.25)
        controller.updateContentHeight(animated: false)
        pumpRunLoop(seconds: 0.1)
        save("settings-typing-dark.png", image: captureWindow(controller.window))

        controller.close()

        // 5 & 6. CandidatePanel (Light & Dark)
        let caret = NSRect(x: 240, y: 420, width: 2, height: 18)
        let sampleRows = [
            CandidateRow(label: "1", text: "你好", comment: ""),
            CandidateRow(label: "2", text: "你好世界", comment: ""),
            CandidateRow(label: "3", text: "拟好", comment: ""),
            CandidateRow(label: "4", text: "泥嚎", comment: ""),
            CandidateRow(label: "5", text: "匿号", comment: ""),
        ]

        CandidatePanel.shared.setAppearance(light)
        CandidatePanel.shared.present(
            rows: sampleRows, highlighted: 0, pageInfo: (pageNo: 1, isLastPage: false), anchor: caret, onPick: { _ in })
        pumpRunLoop(seconds: 0.25)
        save("candidate-panel-light.png", image: captureFloatingPanel(CandidatePanel.shared.window, isDark: false))

        CandidatePanel.shared.setAppearance(dark)
        CandidatePanel.shared.present(
            rows: sampleRows, highlighted: 0, pageInfo: (pageNo: 1, isLastPage: false), anchor: caret, onPick: { _ in })
        pumpRunLoop(seconds: 0.25)
        save("candidate-panel-dark.png", image: captureFloatingPanel(CandidatePanel.shared.window, isDark: true))
        CandidatePanel.shared.hide()

        // 7 & 8. VoiceHUD (Listening & Refining · MLX)
        VoiceHUD.shared.setAppearance(dark)
        VoiceHUD.shared.show(.listening, anchor: caret)
        VoiceHUD.shared.setLevel(0.75)
        pumpRunLoop(seconds: 0.25)
        save("voice-hud-listening.png", image: captureFloatingPanel(VoiceHUD.shared.window, isDark: true))

        VoiceHUD.shared.show(.refining("MLX"), anchor: caret)
        pumpRunLoop(seconds: 0.25)
        save("voice-hud-refining.png", image: captureFloatingPanel(VoiceHUD.shared.window, isDark: true))
        VoiceHUD.shared.hide()

        return failures == 0 ? 0 : 1
    }

    // MARK: - Helpers

    private static func pumpRunLoop(seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Captures a titled `NSWindow` (including its native titlebar & `.preference` toolbar) at 2x Retina.
    private static func captureWindow(_ window: NSWindow) -> NSImage? {
        guard let rootView = window.contentView?.superview ?? window.contentView else { return nil }
        rootView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let bounds = rootView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return nil }

        let scale: CGFloat = 2
        let pixelW = Int(ceil(bounds.width * scale))
        let pixelH = Int(ceil(bounds.height * scale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0)
        else { return nil }
        rep.size = bounds.size

        rootView.cacheDisplay(in: bounds, to: rep)

        let image = NSImage(size: bounds.size)
        image.addRepresentation(rep)
        return image
    }

    /// Captures a floating glass panel over a clean Light or Dark backdrop at 2x Retina.
    private static func captureFloatingPanel(_ window: NSWindow, isDark: Bool) -> NSImage? {
        guard let contentView = window.contentView else { return nil }
        contentView.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let panelSize = contentView.bounds.size
        guard panelSize.width > 0, panelSize.height > 0 else { return nil }

        let pad: CGFloat = 28
        let canvasSize = NSSize(width: panelSize.width + pad * 2, height: panelSize.height + pad * 2)
        let scale: CGFloat = 2
        let pixelW = Int(ceil(canvasSize.width * scale))
        let pixelH = Int(ceil(canvasSize.height * scale))

        guard let canvasRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0)
        else { return nil }
        canvasRep.size = canvasSize

        guard let ctx = NSGraphicsContext(bitmapImageRep: canvasRep) else { return nil }
        let appearance = window.appearance ?? NSAppearance(named: isDark ? .darkAqua : .aqua)!

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        appearance.performAsCurrentDrawingAppearance {
            let fullRect = NSRect(origin: .zero, size: canvasSize)
            let bgColor = isDark
                ? NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.14, alpha: 1.0)
                : NSColor(calibratedRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0)
            bgColor.setFill()
            fullRect.fill()

            let lineColor = isDark
                ? NSColor(white: 1.0, alpha: 0.05)
                : NSColor(white: 0.0, alpha: 0.045)
            lineColor.setFill()
            for y in stride(from: 10.0, to: canvasSize.height, by: 16.0) {
                NSRect(x: 12, y: y, width: canvasSize.width - 24, height: 1).fill()
            }

            let cg = ctx.cgContext
            cg.saveGState()
            cg.translateBy(x: pad, y: pad)
            renderGlassHierarchy(contentView, in: ctx, isDark: isDark, isOuter: true, appearance: appearance)
            cg.restoreGState()
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: canvasSize)
        image.addRepresentation(canvasRep)
        return image
    }

    private static func renderGlassHierarchy(
        _ view: NSView,
        in ctx: NSGraphicsContext,
        isDark: Bool,
        isOuter: Bool,
        appearance: NSAppearance
    ) {
        guard !view.isHidden else { return }
        let bounds = view.bounds
        let cg = ctx.cgContext

        if let glass = view as? NSGlassEffectView {
            let radius = glass.cornerRadius
            let path = NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius)

            if isOuter {
                cg.saveGState()
                let shadow = NSShadow()
                shadow.shadowOffset = NSSize(width: 0, height: -4)
                shadow.shadowBlurRadius = 14
                shadow.shadowColor = NSColor.black.withAlphaComponent(isDark ? 0.45 : 0.16)
                shadow.set()
                let baseFill = isDark
                    ? NSColor(white: 0.14, alpha: 0.62)
                    : NSColor(white: 1.0, alpha: 0.72)
                baseFill.setFill()
                path.fill()
                cg.restoreGState()

                if let tint = glass.tintColor {
                    tint.setFill()
                    path.fill()
                }
                path.lineWidth = 0.75
                (isDark ? NSColor(white: 1.0, alpha: 0.20) : NSColor(white: 0.0, alpha: 0.11)).setStroke()
                path.stroke()
            } else {
                if let tint = glass.tintColor {
                    tint.setFill()
                    path.fill()
                }
                path.lineWidth = 0.6
                (isDark ? NSColor(white: 1.0, alpha: 0.22) : NSColor(white: 1.0, alpha: 0.45)).setStroke()
                path.stroke()
            }

            if let content = glass.contentView {
                cg.saveGState()
                path.addClip()
                cg.translateBy(x: content.frame.origin.x, y: content.frame.origin.y)
                renderGlassHierarchy(content, in: ctx, isDark: isDark, isOuter: false, appearance: appearance)
                cg.restoreGState()
            }
            return
        }

        if let spinner = view as? NSProgressIndicator {
            let center = NSPoint(x: bounds.midX, y: bounds.midY)
            let spokeCount = 8
            let innerR: CGFloat = 2.6
            let outerR: CGFloat = 5.8
            cg.saveGState()
            cg.setLineWidth(1.5)
            cg.setLineCap(.round)
            for i in 0..<spokeCount {
                let angle = CGFloat(i) * (.pi * 2 / CGFloat(spokeCount))
                let alpha = 0.25 + 0.70 * (CGFloat(i) / CGFloat(spokeCount - 1))
                let color = NSColor.labelColor.withAlphaComponent(alpha)
                cg.setStrokeColor(color.cgColor)
                cg.move(to: CGPoint(x: center.x + cos(angle) * innerR, y: center.y + sin(angle) * innerR))
                cg.addLine(to: CGPoint(x: center.x + cos(angle) * outerR, y: center.y + sin(angle) * outerR))
                cg.strokePath()
            }
            cg.restoreGState()
            _ = spinner
            return
        }

        cg.saveGState()
        if view.isFlipped {
            cg.translateBy(x: 0, y: bounds.height)
            cg.scaleBy(x: 1, y: -1)
        }
        let prevCtx = NSGraphicsContext.current
        let drawCtx = NSGraphicsContext(cgContext: cg, flipped: view.isFlipped)
        NSGraphicsContext.current = drawCtx
        appearance.performAsCurrentDrawingAppearance {
            view.draw(bounds)
        }
        NSGraphicsContext.current = prevCtx

        for subview in view.subviews where !subview.isHidden {
            cg.saveGState()
            let f = subview.frame
            if view.isFlipped {
                cg.translateBy(x: f.origin.x, y: f.origin.y + f.height)
                cg.scaleBy(x: 1, y: -1)
            } else {
                cg.translateBy(x: f.origin.x, y: f.origin.y)
            }
            renderGlassHierarchy(subview, in: ctx, isDark: isDark, isOuter: false, appearance: appearance)
            cg.restoreGState()
        }
        cg.restoreGState()
    }

    private static func writePNG(_ image: NSImage, to url: URL) -> Bool {
        guard let tiff = image.tiffRepresentation,
            let bitmap = NSBitmapImageRep(data: tiff),
            let png = bitmap.representation(using: .png, properties: [:])
        else { return false }
        do {
            try png.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
