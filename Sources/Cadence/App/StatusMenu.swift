import CadenceCore
import Cocoa

/// Optional standalone menu bar tray item.
///
/// By default (`VoiceSettings.showMenuBarIcon == false`), Cadence does NOT claim an extra tray icon —
/// its controls live natively inside macOS's system Input Source menu (`CadenceInputController.menu()`).
/// Users who prefer an additional tray icon can enable it in Settings.
final class StatusMenu: NSObject, NSMenuDelegate {
    static let shared = StatusMenu()

    private(set) var statusItem: NSStatusItem?
    let menu = NSMenu()
    private let engine = RimeEngine.shared
    private var installed = false

    /// Injectable for headless UI self-tests; defaults to live microphone permission status.
    var microphoneStatusProvider: () -> PermissionStatus = { MicrophonePermission.status }
    var availableUpdateVersionProvider: () -> String? = {
        MainActor.assumeIsolated { UpdateStore.shared.availableRelease?.version }
    }
    var speechDataReady: Bool?
    var speechDataFailed = false
    var autoRefreshSpeechData = true

    var isVisible: Bool { statusItem != nil }

    func install() {
        if !installed {
            installed = true
            menu.delegate = self
            menu.autoenablesItems = false

            NotificationCenter.default.addObserver(
                self, selector: #selector(stateChanged), name: .voicePhaseChanged, object: nil)
            NotificationCenter.default.addObserver(
                self, selector: #selector(stateChanged), name: .inputModeChanged, object: nil)
            engine.onStateChange = { [weak self] _ in
                NotificationCenter.default.post(name: .rimeStateChanged, object: nil)
                self?.stateChanged()
            }
        }
        setVisible(VoiceSettings.showMenuBarIcon)
    }

    func setVisible(_ visible: Bool) {
        if visible {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
                item.menu = menu
                item.button?.setAccessibilityLabel("Cadence")
                statusItem = item
            }
            refreshIcon()
        } else if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    // MARK: - Icon

    @objc private func stateChanged() {
        refreshIcon()
    }

    private func refreshIcon() {
        guard let button = statusItem?.button else { return }
        let (symbol, tint): (String, NSColor?) =
            switch VoiceStatus.phase {
            case .listening: ("mic.fill", .systemRed)
            case .refining: ("sparkles", .systemTeal)
            case .idle where engine.state == .failed: ("exclamationmark.triangle", nil)
            case .idle: ("mic", nil)
            }
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Cadence")
        image?.isTemplate = true
        button.image = image
        button.contentTintColor = tint
    }

    // MARK: - Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if autoRefreshSpeechData {
            refreshSpeechData()
        }

        // 1. Status line
        let (statusTitle, statusSymbol) = statusText()
        add(statusTitle, enabled: false, symbol: statusSymbol)

        // 2. Conditional attention items (only when user action is required)
        addAttentionItemsIfNeeded()

        // 3. Dynamic mode switch
        let switchTitle = InputStatus.mode == .english ? "Switch to 中文 (Pinyin)" : "Switch to English"
        add(switchTitle, #selector(toggleInputMode), symbol: "character.bubble")

        // 4. Settings, Updates, About, Quit
        menu.addItem(.separator())
        add("Settings…", #selector(openSettings), key: ",", symbol: "gearshape")
        if let version = availableUpdateVersionProvider() {
            add("Update to Cadence \(version)…", #selector(checkForUpdates), symbol: "arrow.down.circle")
        } else {
            add("Check for Updates…", #selector(checkForUpdates), symbol: "arrow.triangle.2.circlepath")
        }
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

    private func statusText() -> (String, String) {
        switch VoiceStatus.phase {
        case .listening: return ("Listening…", "mic.fill")
        case .refining(let label): return ("Refining with \(label)…", "sparkles")
        case .idle:
            switch engine.state {
            case .deploying: return ("Deploying Rime…", "arrow.triangle.2.circlepath")
            case .failed: return ("Rime Failed to Start", "exclamationmark.triangle")
            default: return ("Ready · \(InputStatus.mode.menuLabel)", "checkmark.circle")
            }
        }
    }

    private func addAttentionItemsIfNeeded() {
        let microphone = microphoneStatusProvider()
        switch microphone {
        case .allowed:
            break
        case .notDetermined:
            let item = add("Allow Microphone Access…", #selector(fixMicrophone), symbol: "mic.slash")
            item.representedObject = true
        case .denied:
            let item = add("Microphone Access Denied…", #selector(fixMicrophone), symbol: "mic.slash")
            item.subtitle = "Open Privacy Settings"
            item.representedObject = false
        case .restricted:
            add("Microphone Restricted", enabled: false, symbol: "mic.slash")
        }

        if VoiceAssets.isInstalling {
            add("Downloading Speech Data…", enabled: false, symbol: "arrow.down.circle")
        } else if speechDataFailed {
            let item = add("Speech Data Download Failed", #selector(downloadSpeechData), symbol: "exclamationmark.triangle")
            item.subtitle = "Try Again"
        } else if speechDataReady == false {
            add("Download Speech Data…", #selector(downloadSpeechData), symbol: "arrow.down.circle")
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

    // MARK: - Actions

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

    @objc private func toggleInputMode() {
        NotificationCenter.default.post(name: .toggleInputModeRequested, object: nil)
    }

    @objc private func openSettings() {
        Task { @MainActor in
            SettingsWindowController.shared.show()
        }
    }

    @objc private func checkForUpdates() {
        Task { @MainActor in
            SettingsWindowController.shared.show(tab: .about)
            if UpdateStore.shared.availableRelease == nil && !UpdateStore.shared.isBusy {
                await UpdateStore.shared.checkNow(userInitiated: true)
            }
        }
    }

    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
