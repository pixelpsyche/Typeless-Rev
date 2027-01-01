import CadenceCore
import SwiftUI

/// Root container for the native macOS Settings window content.
struct SettingsRootView: View {
    @Bindable var store: SettingsStore
    let selectedTab: SettingsTab

    var body: some View {
        Group {
            switch selectedTab {
            case .typing:
                TypingSettingsView(store: store)
            case .voice:
                VoiceSettingsView(store: store)
            case .refinement:
                RefinementSettingsView(store: store)
            case .about:
                AboutSettingsView(store: store)
            }
        }
        .frame(width: SettingsWindowController.windowWidth)
    }
}

// MARK: - Typing Tab

private struct TypingSettingsView: View {
    @Bindable var store: SettingsStore

    private static let memoryPolicyOrder: [ModeMemoryPolicy] = [.perApp, .global, .alwaysEnglish]

    var body: some View {
        Form {
            Section {
                Picker("Language Switch Key", selection: $store.modeSwitchKey) {
                    ForEach(ModeSwitchKey.allCases, id: \.self) { key in
                        Text(Self.switchKeyLabel(key)).tag(key)
                    }
                }

                Picker("Input Mode Memory", selection: $store.modeMemoryPolicy) {
                    ForEach(Self.memoryPolicyOrder, id: \.self) { policy in
                        Text(Self.memoryPolicyLabel(policy)).tag(policy)
                    }
                }

                Picker("English Keyboard Layout", selection: $store.englishLayoutID) {
                    ForEach(store.englishLayoutChoices, id: \.id) { choice in
                        Text(choice.name).tag(choice.id)
                    }
                }
            } header: {
                Text("Input Switching")
            } footer: {
                Text("Hold Shift with Caps Lock to toggle real Caps Lock.")
            }

            Section {
                Picker("Chinese Punctuation", selection: $store.chinesePunctuation) {
                    ForEach(ChinesePunctuationStyle.allCases, id: \.self) { style in
                        Text(style.title).tag(style)
                    }
                }

                Toggle("Auto-Space Between CN & EN", isOn: $store.autoSpaceCNEN)
                Toggle("Fuzzy Pinyin", isOn: $store.fuzzyPinyin)
                Toggle("Next-Word Predictions", isOn: $store.pinyinPrediction)
            } header: {
                Text("Pinyin & Bilingual")
            } footer: {
                Text("Next-word predictions toggle immediately. Fuzzy Pinyin redeploys Rime automatically.")
            }

            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Open Rime Folder") {
                            store.openRimeFolder()
                        }
                        Button("Redeploy Rime") {
                            store.redeployRime()
                        }
                        .disabled(store.rimeState != .ready && store.rimeState != .failed)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("User Data & Dictionaries")
                        rimeStatusLabel
                    }
                }

                Toggle("Show Extra Menu Bar Icon", isOn: $store.showMenuBarIcon)
            } header: {
                Text("System & Rime")
            } footer: {
                Text("Cadence controls live inside macOS's Input Source menu. Enable this only if you also want a separate tray icon.")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var rimeStatusLabel: some View {
        switch store.rimeState {
        case .deploying:
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text("Deploying…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                Text("Failed to start")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .ready:
            Text("Ready")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .idle:
            Text("Not started")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private static func switchKeyLabel(_ key: ModeSwitchKey) -> String {
        switch key {
        case .capsLock: return "Caps Lock"
        case .leftShiftTap: return "Left Shift Tap"
        case .capsLockAndLeftShift: return "Caps Lock or Left Shift Tap"
        case .rightShiftTap: return "Right Shift Tap"
        }
    }

    private static func memoryPolicyLabel(_ policy: ModeMemoryPolicy) -> String {
        switch policy {
        case .perApp: return "Per App"
        case .global: return "Keep Global"
        case .alwaysEnglish: return "Always English"
        }
    }
}

// MARK: - Voice Tab

private struct VoiceSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("Push-to-Talk Key", selection: $store.pushToTalkKey) {
                    ForEach(PushToTalkKey.allCases, id: \.self) { key in
                        Text(key.title).tag(key)
                    }
                }

                Picker("Trigger Behavior", selection: $store.triggerMode) {
                    Text("Toggle").tag(TriggerMode.toggle)
                    Text("Hold").tag(TriggerMode.hold)
                }
                .pickerStyle(.segmented)

                Picker("Speech Language", selection: $store.localeIdentifier) {
                    Text("Auto-Detect").tag(VoiceSettings.autoDetect)
                    Divider()
                    ForEach(VoiceSettings.localeChoices, id: \.id) { locale in
                        Text(locale.name).tag(locale.id)
                    }
                    if store.localeIdentifier != VoiceSettings.autoDetect,
                        !VoiceSettings.localeChoices.contains(where: { $0.id == store.localeIdentifier })
                    {
                        Divider()
                        Text(store.localeIdentifier).tag(store.localeIdentifier)
                    }
                }

                Picker("Apple Speech Model", selection: $store.appleSpeechModel) {
                    ForEach(AppleSpeechModelChoice.allCases) { model in
                        Text(model.title).tag(model)
                    }
                }
            } header: {
                Text("Dictation")
            } footer: {
                Text("Apple Speech is faster and avoids mixing Chinese into English. Dictation (F5) uses macOS's legacy short-phrase model.")
            }

            Section("System Readiness") {
                LabeledContent("Microphone") {
                    microphoneControl
                }

                LabeledContent("On-Device Speech Data") {
                    speechDataControl
                }

                LabeledContent("Custom Vocabulary") {
                    HStack(spacing: 8) {
                        if store.customVocabularyCount > 0 {
                            Text("\(store.customVocabularyCount) terms")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button("Open vocabulary.txt…") {
                            store.openVocabularyFile()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var microphoneControl: some View {
        switch store.microphoneStatus {
        case .allowed:
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Allowed")
                    .foregroundStyle(.secondary)
            }
        case .notDetermined:
            HStack(spacing: 8) {
                Text("Not Asked")
                    .foregroundStyle(.secondary)
                Button("Allow…") {
                    store.fixMicrophone()
                }
            }
        case .denied:
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.orange)
                Text("Denied")
                    .foregroundStyle(.secondary)
                Button("Open Settings…") {
                    store.fixMicrophone()
                }
            }
        case .restricted:
            Text("Restricted")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var speechDataControl: some View {
        if store.speechDataInstalling {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("Downloading…")
                    .foregroundStyle(.secondary)
            }
        } else if store.speechDataFailed {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("Failed")
                    .foregroundStyle(.secondary)
                Button("Try Again") {
                    store.downloadSpeechData()
                }
            }
        } else {
            switch store.speechDataReady {
            case .some(true):
                HStack(spacing: 5) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("Ready")
                        .foregroundStyle(.secondary)
                }
            case .some(false):
                HStack(spacing: 8) {
                    Text("Not Installed")
                        .foregroundStyle(.secondary)
                    Button("Download") {
                        store.downloadSpeechData()
                    }
                }
            case .none:
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Checking…")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Refinement Tab

private struct RefinementSettingsView: View {
    @Bindable var store: SettingsStore

    var body: some View {
        Form {
            Section {
                Picker("Refinement Engine", selection: $store.refinementEngine) {
                    ForEach(RefinementEngine.allCases, id: \.self) { engine in
                        Text(Self.engineLabel(engine)).tag(engine)
                    }
                }

                Picker("Refine Mode", selection: $store.refineMode) {
                    ForEach(RefineMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .disabled(store.refinementEngine == .off)
            } header: {
                Text("Post-Processing")
            } footer: {
                Text("Hold Shift when finishing dictation to keep the raw transcript.")
            }

            if store.refinementEngine == .localMLX {
                Section {
                    ForEach(store.mlxModels) { model in
                        MLXModelRow(
                            model: model,
                            isSelected: store.selectedMLXModelID == model.id,
                            status: store.mlxStatus(for: model.id),
                            onSelect: { store.selectMLXModel(model.id) },
                            onDownload: { store.downloadMLXModel(model.id) },
                            onCancel: { store.cancelMLXDownload(model.id) },
                            onLoad: { store.loadMLXModel(model.id) },
                            onOffload: { store.offloadMLXModel(model.id) },
                            onRemove: { store.removeMLXModel(model.id) },
                            onOpenPage: { store.openModelPage(model) })
                    }
                } header: {
                    Text("Local Models")
                } footer: {
                    if store.mlxDisabledByCrash {
                        Text("Local MLX was paused after repeated crashes. Click Load to re-enable.")
                    } else if store.memoryPressurePaused {
                        Text("Temporarily offloaded while macOS is under memory pressure.")
                    } else {
                        Text("On-device MLX 4-bit models: MiniCPM5 1B and Nanbeige 4.3 3B. Runs privately on Apple Silicon.")
                    }
                }

                Section("Memory") {
                    Picker("Auto-Unload When Idle", selection: $store.mlxIdleUnload) {
                        ForEach(MLXIdleUnload.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }

                    Toggle("Unload Under Memory Pressure", isOn: $store.unloadUnderMemoryPressure)
                }
            } else if store.refinementEngine == .externalCLI {
                Section {
                    Picker("Backend", selection: $store.externalCLIBackend) {
                        ForEach(SettingsStore.externalCLIChoices, id: \.self) { backend in
                            Text(Self.cliBackendLabel(backend)).tag(backend)
                        }
                    }

                    ForEach(AgentBackend.cliBackends, id: \.self) { backend in
                        LabeledContent(Self.cliBackendLabel(backend)) {
                            if let path = store.availableAgents[backend] {
                                HStack(spacing: 5) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                    Text("Detected (\(AgentCLI.sourceLabel(for: path)))")
                                        .foregroundStyle(.secondary)
                                }
                            } else {
                                Text("Not Found")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    LabeledContent("Installed CLIs") {
                        HStack(spacing: 8) {
                            if store.isRefreshingAgents {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Button("Refresh") {
                                store.refreshAgents()
                            }
                            .disabled(store.isRefreshingAgents)
                        }
                    }
                } header: {
                    Text("External CLI")
                } footer: {
                    Text("Auto picks the first available CLI in order: Claude Code, Codex, Antigravity.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private static func engineLabel(_ engine: RefinementEngine) -> String {
        switch engine {
        case .localMLX: return "Local MLX"
        case .externalCLI: return "External CLI"
        case .off: return "Off"
        }
    }

    private static func cliBackendLabel(_ backend: AgentBackend) -> String {
        switch backend {
        case .auto: return "Auto"
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .agy: return "Antigravity"
        case .off: return "Off"
        }
    }
}

private struct MLXModelRow: View {
    let model: MLXModelInfo
    let isSelected: Bool
    let status: MLXModelStatus
    let onSelect: () -> Void
    let onDownload: () -> Void
    let onCancel: () -> Void
    let onLoad: () -> Void
    let onOffload: () -> Void
    let onRemove: () -> Void
    let onOpenPage: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onSelect) {
                HStack(spacing: 8) {
                    Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                        .font(.system(size: 14))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.name)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(model.metadataSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 8)

            statusBadge
            actionControls

            Button(action: onOpenPage) {
                Image(systemName: "arrow.up.right.square")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("View \(model.name) on Hugging Face")
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch status {
        case .notDownloaded:
            Text("Not Downloaded")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .downloading(let progress):
            HStack(spacing: 6) {
                ProgressView(value: progress)
                    .frame(width: 48)
                Text("\(Int(progress * 100))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        case .verifying:
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text("Verifying…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .downloaded:
            Text("On Disk")
                .font(.caption)
                .foregroundStyle(.secondary)
        case .loading:
            HStack(spacing: 5) {
                ProgressView()
                    .controlSize(.mini)
                Text("Loading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .loaded:
            HStack(spacing: 4) {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6, height: 6)
                Text("Loaded")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .failed:
            Text("Failed")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder
    private var actionControls: some View {
        switch status {
        case .notDownloaded, .failed:
            Button("Download", action: onDownload)
                .controlSize(.small)
        case .downloading:
            Button("Cancel", action: onCancel)
                .controlSize(.small)
        case .verifying:
            Button("Cancel", action: onCancel)
                .controlSize(.small)
                .disabled(true)
        case .downloaded:
            HStack(spacing: 4) {
                Button("Load", action: onLoad)
                    .controlSize(.small)
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("Remove \(model.name)")
            }
        case .loading:
            Button("Offload", action: onOffload)
                .controlSize(.small)
                .disabled(true)
        case .loaded:
            HStack(spacing: 4) {
                Button("Offload", action: onOffload)
                    .controlSize(.small)
                Button(role: .destructive, action: onRemove) {
                    Image(systemName: "trash")
                }
                .controlSize(.small)
                .help("Remove \(model.name)")
            }
        }
    }
}

// MARK: - About & Updates Tab

private struct AboutSettingsView: View {
    @Bindable var store: SettingsStore

    private var updates: UpdateStore { store.updateStore }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    appIconView
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cadence")
                            .font(.title3.weight(.semibold))
                        Text("Version \(store.appVersion) (\(store.appBuildNumber))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("GitHub") {
                        store.openURL(UpdateClient.repositoryURL)
                    }
                    .buttonStyle(.link)
                }
                .padding(.vertical, 2)
            }

            Section {
                updateStatusRow

                Toggle("Automatically check for updates", isOn: $store.automaticallyCheckForUpdates)

                Toggle("Automatically download and install updates", isOn: $store.automaticallyInstallUpdates)
                    .disabled(!store.automaticallyCheckForUpdates)
            } header: {
                Text("Software Update")
            } footer: {
                Text("Updates come from GitHub Releases and are verified against Pixel Psyche LLC's Developer ID signature before installing.")
            }

            Section {
                HStack(spacing: 16) {
                    Button("Releases") {
                        store.openURL(UpdateClient.releasesURL)
                    }
                    .buttonStyle(.link)

                    Button("Report an Issue") {
                        store.openURL(UpdateClient.issuesURL)
                    }
                    .buttonStyle(.link)

                    Spacer()

                    Text("© 2026 Pixel Psyche LLC")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var appIconView: some View {
        if let icon = NSImage(named: "AppIcon") ?? NSApp.applicationIconImage {
            Image(nsImage: icon)
                .resizable()
                .frame(width: 44, height: 44)
        } else {
            Image(systemName: "keyboard")
                .font(.system(size: 28))
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
        }
    }

    @ViewBuilder
    private var updateStatusRow: some View {
        switch updates.state {
        case .idle:
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check GitHub Releases for updates")
                    if let checked = updates.lastCheckedAt {
                        Text("Last checked \(checked.formatted(.relative(presentation: .named)))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Check Now") {
                    store.checkForUpdates()
                }
            }

        case .checking:
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking GitHub Releases…")
                    .foregroundStyle(.secondary)
                Spacer()
            }

        case .upToDate(let checkedAt):
            HStack {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cadence is up to date")
                    Text("Version \(store.appVersion) · Checked \(checkedAt.formatted(.relative(presentation: .named)))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Check Now") {
                    store.checkForUpdates()
                }
            }

        case .available(let release):
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cadence \(release.version) is available")
                            .fontWeight(.medium)
                        if let published = release.publishedAt {
                            Text("Released \(published.formatted(date: .abbreviated, time: .omitted)) · Dictionaries and permissions stay intact")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Dictionaries, models, and permissions stay intact")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                }

                if let notes = release.notes, !notes.isEmpty {
                    ScrollView {
                        Text(notes)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .frame(maxHeight: 96)
                    .padding(8)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }

                HStack(spacing: 8) {
                    if updates.isDebugBuild {
                        Button("Open Release on GitHub") {
                            store.openURL(release.page)
                        }
                        .buttonStyle(.borderedProminent)
                        Text("Debug builds aren't replaced in place")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("Install and Restart") {
                            store.installUpdate(release)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Release Notes") {
                            store.openURL(release.page)
                        }
                        Spacer()
                        Button("Skip This Version") {
                            store.skipUpdate(release)
                        }
                    }
                }
            }
            .padding(.vertical, 2)

        case .downloading(let release, let progress):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if let progress {
                        Text("Downloading Cadence \(release.version) (\(Int((progress * 100).rounded()))%)…")
                    } else {
                        Text("Downloading Cadence \(release.version)…")
                    }
                    Spacer()
                    Button("Cancel") {
                        store.cancelUpdateInstall()
                    }
                }
                if let progress {
                    ProgressView(value: progress, total: 1.0)
                } else {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .padding(.vertical, 2)

        case .verifying(let release):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verifying Cadence \(release.version)…")
                    Text("Checking SHA-256 checksum and Developer ID signature")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    store.cancelUpdateInstall()
                }
            }

        case .installing(let release):
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Installing Cadence \(release.version)…")
                    Text("Replacing input method bundle and refreshing registration")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

        case .failed(let message, let release):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(release.map { "Couldn't install Cadence \($0.version)" } ?? "Update check failed")
                            .fontWeight(.medium)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 8) {
                    if let release {
                        Button("Retry") {
                            store.installUpdate(release)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Open Download Page") {
                            store.openURL(release.page)
                        }
                    } else {
                        Button("Try Again") {
                            store.checkForUpdates()
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}
