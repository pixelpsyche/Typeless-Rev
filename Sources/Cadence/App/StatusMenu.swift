import CadenceCore
import Cocoa

/// The menu bar icon: Cadence's control surface. Rebuilt dynamically on open.
final class StatusMenu: NSObject, NSMenuDelegate {
    let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let menu = NSMenu()
    private let engine = RimeEngine.shared
    private var mlxItem: NSMenuItem?
    private var speechDataReady: Bool?
    private var speechDataFailed = false

    func install() {
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        statusItem.button?.setAccessibilityLabel("Cadence")
        refreshIcon()

        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged), name: .voicePhaseChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged), name: .inputModeChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(mlxChanged), name: .mlxModelChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged), name: .memoryTierChanged, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(stateChanged), name: .agentAvailabilityChanged, object: nil)
        engine.onStateChange = { [weak self] _ in self?.stateChanged() }
    }

    // MARK: - Icon

    @objc private func stateChanged() {
        refreshIcon()
    }

    @objc private func mlxChanged() {
        guard let mlxItem else { return }
        mlxItem.subtitle = mlxStatus()
        mlxItem.submenu = mlxSubmenu()
    }

    private func refreshIcon() {
        let (symbol, tint): (String, NSColor?) =
            switch VoiceStatus.phase {
            case .listening: ("mic.fill", .systemRed)
            case .refining: ("sparkles", .systemTeal)
            case .idle where engine.state == .failed: ("exclamationmark.triangle", nil)
            case .idle: ("mic", nil)
            }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Cadence")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.contentTintColor = tint
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        refreshSpeechData()
        MLXModelInstaller.shared.refresh()
        Task { await AgentRefiner.shared.refreshAvailability() }

        let (statusTitle, statusSymbol) = statusText()
        add(statusTitle, enabled: false, symbol: statusSymbol)
        if let note = memoryNote() {
            add(note, enabled: false, symbol: "memorychip")
        } else if VoiceSettings.mlxDisabledByCrash {
            let item = add("Local MLX paused after crash", #selector(reenableMLXAfterCrash), symbol: "exclamationmark.triangle")
            item.subtitle = "Re-enable"
        } else if VoiceSettings.refinementEngine == .localMLX, let reason = mlxFallbackReason() {
            add("Raw speech: Local MLX \(reason)", enabled: false, symbol: "info.circle")
        }

        section("Setup")
        addPermissionItems()
        add("Open Custom Vocabulary…", #selector(openVocabularyFile), symbol: "text.badge.plus")

        section("Speech Recognition")
        addChoices(
            "Push-to-Talk Key", symbol: "keyboard", #selector(selectKey(_:)),
            PushToTalkKey.allCases.map { ($0.rawValue, $0.title) }, selected: VoiceSettings.pushToTalkKey.rawValue)
        addChoices(
            "Key Behavior", symbol: "hand.tap", #selector(selectTriggerMode(_:)),
            TriggerMode.allCases.map { ($0.rawValue, $0.title) }, selected: VoiceSettings.triggerMode.rawValue)
        let languages = [(id: VoiceSettings.autoDetect, name: "Auto-Detect")] + VoiceSettings.localeChoices
        addChoices(
            "Speech Language", symbol: "globe", #selector(selectLanguage(_:)),
            languages.map { ($0.id, $0.name) }, selected: VoiceSettings.localeIdentifier, separatorAfterFirst: true)
        addChoices(
            "Speech Engine", symbol: "waveform", #selector(selectEngine(_:)),
            VoiceSettings.SpeechEngine.allCases.map { ($0.rawValue, $0.title) },
            selected: VoiceSettings.speechEngine.rawValue)

        section("Text Refinement")
        addChoices(
            "Refinement Engine", symbol: "sparkles", #selector(selectRefinementEngine(_:)),
            RefinementEngine.allCases.map { ($0.rawValue, $0.title) },
            selected: VoiceSettings.refinementEngine.rawValue)
        addChoices(
            "Refine Mode", symbol: "wand.and.stars", #selector(selectRefineMode(_:)),
            RefineMode.allCases.map { ($0.rawValue, $0.title) },
            selected: VoiceSettings.refineMode.rawValue)

        let mlx = add("Local MLX Model", symbol: "cpu")
        mlx.isEnabled = true
        mlx.subtitle = mlxStatus()
        mlx.submenu = mlxSubmenu()
        mlxItem = mlx

        addChoices(
            "Unload MLX When Idle", symbol: "clock.arrow.circlepath", #selector(selectIdleUnload(_:)),
            VoiceSettings.idleUnloadChoices.map { (String($0.minutes), $0.title) },
            selected: String(VoiceSettings.mlxIdleUnloadMinutes))

        let downgrade = add(
            "Auto-Downgrade Under Memory Pressure",
            #selector(toggleAutoDowngrade),
            symbol: "gauge.with.dots.needle.33percent")
        downgrade.state = VoiceSettings.autoDowngrade ? .on : .off

        addAgentBackendMenu()
        add(detectedAgentsSummary(), enabled: false, symbol: "terminal")

        section("Bilingual Typing")
        add("Switch Mode (English / 中文)", #selector(toggleInputMode), symbol: "character.bubble")
        addChoices(
            "Language Switch Key", symbol: "capslock", #selector(selectModeSwitchKey(_:)),
            ModeSwitchKey.allCases.map { ($0.rawValue, $0.title) },
            selected: VoiceSettings.modeSwitchKey.rawValue)
        addChoices(
            "Input Mode Memory", symbol: "macwindow", #selector(selectModeMemoryPolicy(_:)),
            ModeMemoryPolicy.allCases.map { ($0.rawValue, $0.title) },
            selected: VoiceSettings.modeMemoryPolicy.rawValue)
        addChoices(
            "Chinese Mode Punctuation", symbol: "textformat.abc", #selector(selectChinesePunctuation(_:)),
            ChinesePunctuationStyle.allCases.map { ($0.rawValue, $0.title) },
            selected: VoiceSettings.chinesePunctuation.rawValue)
        let autoSpace = add("Auto-Space Between CN & EN", #selector(toggleAutoSpaceCNEN), symbol: "space")
        autoSpace.state = VoiceSettings.autoSpaceCNEN ? .on : .off
        let prediction = add("Next-Word Predictions", #selector(togglePinyinPrediction), symbol: "text.bubble")
        prediction.state = VoiceSettings.pinyinPrediction ? .on : .off
        let fuzzy = add("Fuzzy Pinyin (zh/z, en/eng)", #selector(toggleFuzzyPinyin), symbol: "character.textbox")
        fuzzy.state = VoiceSettings.fuzzyPinyin ? .on : .off
        addChoices(
            "English Keyboard Layout", symbol: "character.cursor.ibeam", #selector(selectLayout(_:)),
            KeyboardLayout.choices.map { ($0.id, $0.name) }, selected: KeyboardLayout.english)
        add("Open Rime Folder", #selector(openRimeFolder), symbol: "folder")
        let redeploy = add("Redeploy Rime", #selector(redeployRime), symbol: "arrow.clockwise")
        redeploy.isEnabled = engine.state == .ready || engine.state == .failed

        menu.addItem(.separator())
        add("About Cadence", #selector(showAbout), symbol: "info.circle")
        add("Quit Cadence", #selector(quit), key: "q", symbol: "power")
    }

    @discardableResult
    private func add(
        _ title: String, _ action: Selector? = nil, key: String = "", enabled: Bool = true, symbol: String? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        item.isEnabled = enabled && action != nil
        if let symbol { item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        menu.addItem(item)
        return item
    }

    private func section(_ title: String) {
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: title))
    }

    private func addChoices(
        _ title: String, symbol: String, _ action: Selector, _ choices: [(id: String, name: String)],
        selected: String, separatorAfterFirst: Bool = false
    ) {
        let parent = add(title, symbol: symbol)
        parent.isEnabled = true
        parent.subtitle = choices.first { $0.id == selected }?.name
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (index, choice) in choices.enumerated() {
            if separatorAfterFirst && index == 1 { submenu.addItem(.separator()) }
            let item = NSMenuItem(title: choice.name, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = choice.id
            item.state = choice.id == selected ? .on : .off
            submenu.addItem(item)
        }
        parent.submenu = submenu
    }

    private func addAgentBackendMenu() {
        let available = AgentRefiner.available.isEmpty ? AgentRefiner.discoverSync() : AgentRefiner.available
        let selected = VoiceSettings.agentBackend
        let parent = add("External CLI Backend", symbol: "terminal")
        parent.isEnabled = true
        if selected == .auto, let resolved = AgentCLI.pickAutoBackend(available: available) {
            parent.subtitle = "Auto (\(resolved.0.shortName))"
        } else {
            parent.subtitle = selected.title
        }

        let submenu = NSMenu()
        submenu.autoenablesItems = false
        for (index, backend) in AgentBackend.allCases.enumerated() {
            if index == 2 { submenu.addItem(.separator()) }
            let item = NSMenuItem(title: backend.title, action: #selector(selectAgentBackend(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = backend.rawValue
            item.state = backend == selected ? .on : .off
            if AgentBackend.cliBackends.contains(backend) {
                item.subtitle = available[backend].map { "Installed (\(AgentCLI.sourceLabel(for: $0)))" } ?? "Not Found"
            }
            submenu.addItem(item)
        }
        parent.submenu = submenu
    }

    private func detectedAgentsSummary() -> String {
        let available = AgentRefiner.available.isEmpty ? AgentRefiner.discoverSync() : AgentRefiner.available
        let names = AgentBackend.cliBackends.filter { available[$0] != nil }.map(\.shortName)
        return names.isEmpty ? "CLI Agents: None detected" : "CLI Agents: \(names.joined(separator: " · "))"
    }

    private func statusText() -> (String, String) {
        switch VoiceStatus.phase {
        case .listening: return ("Listening…", "mic.fill")
        case .refining(let label): return ("Refining with \(label)…", "sparkles")
        case .idle:
            switch engine.state {
            case .deploying: return ("Deploying Rime…", "arrow.triangle.2.circlepath")
            case .failed: return ("Rime failed to start", "exclamationmark.triangle")
            default: return ("Ready · \(InputStatus.mode.menuLabel)", "checkmark.circle")
            }
        }
    }

    // MARK: - Permissions & Speech Data

    private func addPermissionItems() {
        let microphone = MicrophonePermission.status
        if let action = microphone.actionTitle {
            let item = add(microphone.menuTitle("Microphone"), #selector(fixMicrophone), symbol: "mic.slash")
            item.subtitle = action
            item.representedObject = microphone == .notDetermined
        } else {
            add(microphone.menuTitle("Microphone"), enabled: false, symbol: "mic")
        }

        let speechData = "arrow.down.circle"
        if VoiceAssets.isInstalling {
            add("Speech Data: Downloading…", enabled: false, symbol: speechData)
        } else if speechDataFailed {
            add("Speech Data: Download Failed", #selector(downloadSpeechData), symbol: "exclamationmark.triangle")
                .subtitle = "Try Again"
        } else {
            switch speechDataReady {
            case .some(true): add("Speech Data: Ready", enabled: false, symbol: "checkmark.circle")
            case .some(false):
                add("Speech Data: Not Installed", #selector(downloadSpeechData), symbol: speechData).subtitle = "Download…"
            case .none: add("Speech Data: Checking…", enabled: false, symbol: speechData)
            }
        }
    }

    private func speechLocales() -> [Locale] {
        VoiceSettings.recognition(hint: nil).locales
    }

    private func refreshSpeechData() {
        let locales = speechLocales()
        Task {
            let ready = await VoiceAssets.areInstalled(locales: locales, model: VoiceSettings.speechModel)
            await MainActor.run { self.speechDataReady = ready }
        }
    }

    // MARK: - Memory & Local MLX

    private func memoryNote() -> String? {
        guard MemoryGovernor.tier > 0, VoiceSettings.refinementEngine == .localMLX else { return nil }
        return "Memory pressure: Local MLX paused"
    }

    private func mlxFallbackReason() -> String? {
        switch MLXModelInstaller.shared.state {
        case .notInstalled: return "model not downloaded"
        case .downloading(_, let fraction): return "downloading (\(Int(fraction * 100))%)"
        case .verifying: return "verifying download"
        case .failed: return "download failed"
        case .installed:
            if VoiceSettings.mlxOffloaded { return "is offloaded" }
            return nil
        }
    }

    private func mlxStatus() -> String {
        let model = MLXRefiner.currentModel
        switch MLXModelInstaller.shared.state {
        case .notInstalled:
            return "\(model.shortName) · Not Downloaded"
        case .downloading(_, let fraction):
            return "\(model.shortName) · Downloading \(Int(fraction * 100))%"
        case .verifying:
            return "\(model.shortName) · Verifying…"
        case .failed:
            return "\(model.shortName) · Download Failed"
        case .installed(let bytes):
            switch MLXRefiner.residency {
            case .loaded: return "\(model.shortName) · Loaded (\(Self.size(bytes)))"
            case .loading: return "\(model.shortName) · Loading…"
            case .offloaded: return "\(model.shortName) · Ready (\(Self.size(bytes)))"
            }
        }
    }

    private func mlxSubmenu() -> NSMenu {
        let submenu = NSMenu()
        submenu.autoenablesItems = false
        let current = MLXRefiner.currentModel

        func actionItem(_ title: String, _ action: Selector?, object: Any? = nil) {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            entry.isEnabled = action != nil
            entry.representedObject = object
            submenu.addItem(entry)
        }

        // Model picker (strictly < 2B MLX 4-bit + allowlisted Nanbeige4.3-3B).
        for model in LocalMLXModel.allCases {
            let item = NSMenuItem(title: model.title, action: #selector(selectMLXModel(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = model.rawValue
            item.state = model == current ? .on : .off
            item.subtitle = MLXRefiner.isInstalled(model) ? "Downloaded" : "Not Downloaded"
            submenu.addItem(item)
        }

        submenu.addItem(.separator())

        switch MLXModelInstaller.shared.state {
        case .notInstalled:
            actionItem(current.downloadTitle, #selector(downloadMLXModel))
        case .downloading:
            actionItem("Cancel Download", #selector(cancelMLXDownload))
        case .verifying:
            actionItem("Verifying SHA-256 checksum…", nil)
        case .failed(let message):
            actionItem(message, nil)
            actionItem("Try Again", #selector(downloadMLXModel))
        case .installed:
            switch MLXRefiner.residency {
            case .loaded:
                actionItem("Offload from Memory", #selector(offloadMLXModel))
            case .loading:
                actionItem("Loading into GPU memory…", nil)
                actionItem("Cancel and Offload", #selector(offloadMLXModel))
            case .offloaded:
                actionItem("Load into Memory", #selector(loadMLXModel))
            }
            actionItem("Uninstall Model (Move to Trash)", #selector(removeMLXModel))
        }

        submenu.addItem(.separator())
        actionItem("Open Model Page on Hugging Face…", #selector(openMLXModelSource))

        return submenu
    }

    private static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - Actions

    @objc private func selectLanguage(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { VoiceSettings.setLocale(id) }
    }

    @objc private func fixMicrophone(_ sender: NSMenuItem) {
        if sender.representedObject as? Bool == true {
            MicrophonePermission.request { _ in }
        } else {
            MicrophonePermission.openSettings()
        }
    }

    @objc private func downloadSpeechData() {
        speechDataFailed = false
        VoiceAssets.install(locales: speechLocales(), model: VoiceSettings.speechModel) { [weak self] result in
            if case .failure(let error) = result {
                Log.app.error("speech data install failed: \(error.message, privacy: .public)")
                self?.speechDataFailed = true
            }
            self?.speechDataReady = nil
            self?.refreshSpeechData()
        }
    }

    @objc private func openVocabularyFile() {
        let url = AppPaths.ensureVocabularyFile()
        NSWorkspace.shared.open(url)
    }

    @objc private func selectKey(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let key = PushToTalkKey(rawValue: raw) {
            VoiceSettings.setPushToTalkKey(key)
            DictationKeyRemap.sync()
        }
    }

    @objc private func selectTriggerMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = TriggerMode(rawValue: raw) {
            VoiceSettings.setTriggerMode(mode)
        }
    }

    @objc private func selectEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let engine = VoiceSettings.SpeechEngine(rawValue: raw)
        else { return }
        VoiceSettings.setSpeechEngine(engine)
    }

    @objc private func selectRefinementEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let engine = RefinementEngine(rawValue: raw) else { return }
        VoiceSettings.setRefinementEngine(engine)
        if engine == .localMLX {
            VoiceSettings.setMLXDisabledByCrash(false)
            VoiceSettings.setMLXCrashes(0)
        } else {
            Task { await MLXRefiner.shared.unload() }
        }
    }

    @objc private func selectMLXModel(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let model = LocalMLXModel(rawValue: raw) else { return }
        Task {
            await MLXRefiner.shared.switchModel(to: model)
            await MainActor.run { MLXModelInstaller.shared.refresh(for: model) }
        }
    }

    @objc private func selectIdleUnload(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let minutes = Int(raw) else { return }
        VoiceSettings.setMLXIdleUnloadMinutes(minutes)
        Task { await MLXRefiner.shared.idleUnloadSettingChanged() }
    }

    @objc private func toggleAutoDowngrade() {
        VoiceSettings.setAutoDowngrade(!VoiceSettings.autoDowngrade)
        MemoryGovernor.shared.settingChanged()
    }

    @objc private func reenableMLXAfterCrash() {
        VoiceSettings.setMLXDisabledByCrash(false)
        VoiceSettings.setMLXCrashes(0)
        VoiceSettings.setRefinementEngine(.localMLX)
    }

    @objc private func downloadMLXModel() { MLXModelInstaller.shared.install(MLXRefiner.currentModel) }
    @objc private func cancelMLXDownload() { MLXModelInstaller.shared.cancel() }
    @objc private func loadMLXModel() { Task { await MLXRefiner.shared.load() } }
    @objc private func offloadMLXModel() { Task { await MLXRefiner.shared.offload() } }
    @objc private func removeMLXModel() { MLXModelInstaller.shared.remove(MLXRefiner.currentModel) }
    @objc private func openMLXModelSource() { NSWorkspace.shared.open(MLXRefiner.currentModel.sourceURL) }

    @objc private func selectAgentBackend(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let backend = AgentBackend(rawValue: raw) {
            VoiceSettings.setAgentBackend(backend)
        }
    }

    @objc private func selectRefineMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = RefineMode(rawValue: raw) {
            VoiceSettings.setRefineMode(mode)
        }
    }

    @objc private func toggleInputMode() {
        NotificationCenter.default.post(name: .toggleInputModeRequested, object: nil)
    }

    @objc private func selectModeSwitchKey(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let key = ModeSwitchKey(rawValue: raw) {
            VoiceSettings.setModeSwitchKey(key)
        }
    }

    @objc private func selectModeMemoryPolicy(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let policy = ModeMemoryPolicy(rawValue: raw) {
            VoiceSettings.setModeMemoryPolicy(policy)
        }
    }

    @objc private func selectChinesePunctuation(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let style = ChinesePunctuationStyle(rawValue: raw) {
            VoiceSettings.setChinesePunctuation(style)
        }
    }

    @objc private func toggleAutoSpaceCNEN() {
        VoiceSettings.setAutoSpaceCNEN(!VoiceSettings.autoSpaceCNEN)
    }

    @objc private func togglePinyinPrediction() {
        let next = !VoiceSettings.pinyinPrediction
        VoiceSettings.setPinyinPrediction(next)
        engine.setPredictionEnabled(next)
    }

    @objc private func toggleFuzzyPinyin() {
        let next = !VoiceSettings.fuzzyPinyin
        VoiceSettings.setFuzzyPinyin(next)
        engine.syncFuzzyPinyin(next, redeployIfChanged: true)
    }

    @objc private func selectLayout(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { KeyboardLayout.setEnglish(id) }
    }

    @objc private func openRimeFolder() {
        NSWorkspace.shared.open(AppPaths.userDataDir)
    }

    @objc private func redeployRime() {
        engine.redeploy()
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
