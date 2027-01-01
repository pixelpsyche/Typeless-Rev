import AppKit
import CadenceCore
import Foundation
import Observation

extension Notification.Name {
    static let rimeStateChanged = Notification.Name("CadenceRimeStateChanged")
}

/// Top-level tabs in the native macOS Settings window.
enum SettingsTab: String, CaseIterable, Identifiable {
    case typing
    case voice
    case refinement
    case about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .typing: return "Typing"
        case .voice: return "Voice"
        case .refinement: return "Refinement"
        case .about: return "About"
        }
    }

    var symbolName: String {
        switch self {
        case .typing: return "keyboard"
        case .voice: return "mic"
        case .refinement: return "sparkles"
        case .about: return "info.circle"
        }
    }

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier("CadenceSettingsTab.\(rawValue)")
    }
}

/// Apple's on-device speech recognition models exposed in Voice settings.
enum AppleSpeechModelChoice: String, CaseIterable, Identifiable {
    case longForm
    case dictation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .longForm: return "Apple Speech (Recommended)"
        case .dictation: return "Dictation (F5)"
        }
    }

    init(speechEngine: VoiceSettings.SpeechEngine) {
        self = speechEngine == .dictation ? .dictation : .longForm
    }

    var speechEngine: VoiceSettings.SpeechEngine {
        switch self {
        case .longForm: return .apple
        case .dictation: return .dictation
        }
    }
}

/// Idle timeout before automatically offloading a resident local MLX model from memory.
enum MLXIdleUnload: Int, CaseIterable, Identifiable {
    case off = 0
    case twoMinutes = 2
    case fiveMinutes = 5
    case fifteenMinutes = 15
    case thirtyMinutes = 30

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .twoMinutes: return "2 min"
        case .fiveMinutes: return "5 min"
        case .fifteenMinutes: return "15 min"
        case .thirtyMinutes: return "30 min"
        }
    }
}

/// Presentation metadata derived directly from `CadenceCore.LocalMLXModel`.
struct MLXModelInfo: Identifiable, Equatable {
    let model: LocalMLXModel
    let quantization: String
    let note: String?

    var id: String { model.id }
    var name: String {
        switch model {
        case .minicpm5_1b: return "MiniCPM5 1B"
        case .nanbeige43_3b: return "Nanbeige 4.3 3B"
        }
    }
    var sizeLabel: String { "~\(model.downloadSizeLabel)" }
    var huggingFaceRepoID: String { model.repository }
    var modelPageURL: URL { model.sourceURL }

    var metadataSummary: String {
        if let note, !note.isEmpty {
            return "\(quantization) · \(sizeLabel) · \(note)"
        }
        return "\(quantization) · \(sizeLabel)"
    }

    static let curated: [MLXModelInfo] = LocalMLXModel.allCases.map { model in
        switch model {
        case .minicpm5_1b:
            return MLXModelInfo(model: model, quantization: "4-bit", note: "Fast")
        case .nanbeige43_3b:
            return MLXModelInfo(model: model, quantization: "OptiQ 4-bit", note: "Looped 3B")
        }
    }
}

/// Lifecycle state of an on-device MLX model.
enum MLXModelStatus: Equatable {
    case notDownloaded
    case downloading(Double)
    case verifying
    case downloaded
    case loading
    case loaded
    case failed(String)
}

/// Adapter seam between the Settings UI and the local MLX runtime (`MLXRefiner` / `MLXModelInstaller`).
@MainActor
protocol MLXSettingsBridge: AnyObject {
    var models: [MLXModelInfo] { get }
    var selectedModelID: String { get set }
    var onChange: (() -> Void)? { get set }
    func status(for modelID: String) -> MLXModelStatus
    func download(modelID: String)
    func cancelDownload(modelID: String)
    func load(modelID: String)
    func offload(modelID: String)
    func remove(modelID: String)
}

/// Live bridge wired directly to `MLXModelInstaller.shared` and `MLXRefiner.shared`.
@MainActor
final class LiveMLXSettingsBridge: MLXSettingsBridge {
    let models: [MLXModelInfo] = MLXModelInfo.curated
    var onChange: (() -> Void)?

    private var observers: [NSObjectProtocol] = []

    init() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .mlxModelChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onChange?()
                }
            })
        observers.append(
            center.addObserver(forName: .memoryTierChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onChange?()
                }
            })
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var selectedModelID: String {
        get { VoiceSettings.mlxModel.id }
        set {
            guard let model = LocalMLXModel(rawValue: newValue), LocalMLXModel.isAllowed(model) else { return }
            guard model != VoiceSettings.mlxModel else { return }
            VoiceSettings.setMLXModel(model)
            MLXModelInstaller.shared.refresh(for: model)
            Task { await MLXRefiner.shared.switchModel(to: model) }
            onChange?()
        }
    }

    func status(for modelID: String) -> MLXModelStatus {
        guard let model = LocalMLXModel(rawValue: modelID) else { return .notDownloaded }

        switch MLXModelInstaller.shared.state {
        case .downloading(let active, let fraction) where active == model:
            return .downloading(fraction)
        case .verifying(let active) where active == model:
            return .verifying
        case .failed(let message) where model == MLXRefiner.currentModel && !MLXRefiner.isInstalled(model):
            return .failed(message)
        default:
            break
        }

        if MLXRefiner.loadedModel == model {
            switch MLXRefiner.residency {
            case .loaded: return .loaded
            case .loading: return .loading
            case .offloaded: break
            }
        }

        return MLXRefiner.isInstalled(model) ? .downloaded : .notDownloaded
    }

    func download(modelID: String) {
        guard let model = LocalMLXModel(rawValue: modelID), LocalMLXModel.isAllowed(model) else { return }
        selectedModelID = model.id
        MLXModelInstaller.shared.install(model)
        onChange?()
    }

    func cancelDownload(modelID: String) {
        _ = modelID
        MLXModelInstaller.shared.cancel()
        onChange?()
    }

    func load(modelID: String) {
        guard let model = LocalMLXModel(rawValue: modelID), LocalMLXModel.isAllowed(model) else { return }
        VoiceSettings.setMLXModel(model)
        Task {
            if MLXRefiner.loadedModel != model {
                await MLXRefiner.shared.unload()
            }
            await MLXRefiner.shared.load()
        }
        onChange?()
    }

    func offload(modelID: String) {
        _ = modelID
        Task { await MLXRefiner.shared.offload() }
        onChange?()
    }

    func remove(modelID: String) {
        guard let model = LocalMLXModel(rawValue: modelID) else { return }
        MLXModelInstaller.shared.remove(model)
        onChange?()
    }
}

/// In-memory bridge used by headless `--selftest-ui` and `--screenshot-ui` so tests never touch real MLX weights on disk.
@MainActor
final class PreviewMLXSettingsBridge: MLXSettingsBridge {
    let models: [MLXModelInfo] = MLXModelInfo.curated
    var onChange: (() -> Void)?

    private var statuses: [String: MLXModelStatus] = [:]

    var selectedModelID: String {
        get { VoiceSettings.mlxModel.id }
        set {
            guard let model = LocalMLXModel(rawValue: newValue) else { return }
            VoiceSettings.setMLXModel(model)
            onChange?()
        }
    }

    func status(for modelID: String) -> MLXModelStatus {
        statuses[modelID] ?? .notDownloaded
    }

    func download(modelID: String) {
        statuses[modelID] = .downloaded
        selectedModelID = modelID
        onChange?()
    }

    func cancelDownload(modelID: String) {
        statuses[modelID] = .notDownloaded
        onChange?()
    }

    func load(modelID: String) {
        for key in statuses.keys where statuses[key] == .loaded {
            statuses[key] = .downloaded
        }
        statuses[modelID] = .loaded
        selectedModelID = modelID
        onChange?()
    }

    func offload(modelID: String) {
        if statuses[modelID] == .loaded || statuses[modelID] == .loading {
            statuses[modelID] = .downloaded
        }
        onChange?()
    }

    func remove(modelID: String) {
        statuses[modelID] = .notDownloaded
        onChange?()
    }

    func setPreviewStatus(_ status: MLXModelStatus?, for modelID: String) {
        statuses[modelID] = status
        onChange?()
    }
}

/// Observable settings adapter shared by the native macOS Settings window.
@MainActor
@Observable
final class SettingsStore {
    static let shared = SettingsStore()

    @ObservationIgnored
    var mlxBridge: any MLXSettingsBridge {
        didSet {
            mlxBridge.onChange = { [weak self] in
                self?.syncMLXState()
            }
            syncMLXState()
        }
    }

    let updateStore: UpdateStore

    @ObservationIgnored private var isReloading = false
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    // MARK: - Typing

    var modeSwitchKey: ModeSwitchKey = .capsLock {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setModeSwitchKey(modeSwitchKey)
        }
    }

    var modeMemoryPolicy: ModeMemoryPolicy = .perApp {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setModeMemoryPolicy(modeMemoryPolicy)
        }
    }

    var englishLayoutID: String = KeyboardLayout.pinyinBase {
        didSet {
            guard !isReloading else { return }
            KeyboardLayout.setEnglish(englishLayoutID)
        }
    }

    var englishLayoutChoices: [(id: String, name: String)] = []

    var chinesePunctuation: ChinesePunctuationStyle = .ascii {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setChinesePunctuation(chinesePunctuation)
        }
    }

    var autoSpaceCNEN = false {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setAutoSpaceCNEN(autoSpaceCNEN)
        }
    }

    var fuzzyPinyin = false {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setFuzzyPinyin(fuzzyPinyin)
            RimeEngine.shared.syncFuzzyPinyin(fuzzyPinyin, redeployIfChanged: true)
            rimeState = RimeEngine.shared.state
        }
    }

    var pinyinPrediction = true {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setPinyinPrediction(pinyinPrediction)
            RimeEngine.shared.setPredictionEnabled(pinyinPrediction)
        }
    }

    var showMenuBarIcon = false {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setShowMenuBarIcon(showMenuBarIcon)
            StatusMenu.shared.setVisible(showMenuBarIcon)
        }
    }

    var rimeState: RimeEngine.State = .idle

    // MARK: - Voice

    var pushToTalkKey: PushToTalkKey = .rightOption {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setPushToTalkKey(pushToTalkKey)
            DictationKeyRemap.sync()
        }
    }

    var triggerMode: TriggerMode = .toggle {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setTriggerMode(triggerMode)
        }
    }

    var localeIdentifier: String = VoiceSettings.autoDetect {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setLocale(localeIdentifier)
            refreshSpeechDataStatus()
        }
    }

    var appleSpeechModel: AppleSpeechModelChoice = .longForm {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setSpeechEngine(appleSpeechModel.speechEngine)
            refreshSpeechDataStatus()
        }
    }

    var microphoneStatus: PermissionStatus = .notDetermined
    var speechDataReady: Bool?
    var speechDataInstalling = false
    var speechDataFailed = false
    var customVocabularyCount = 0

    // MARK: - Refinement

    var refinementEngine: RefinementEngine = .localMLX {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setRefinementEngine(refinementEngine)
            if refinementEngine != .localMLX {
                Task { await MLXRefiner.shared.unload() }
            }
            onLayoutAffectingChange?()
        }
    }

    var refineMode: RefineMode = .polish {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setRefineMode(refineMode)
        }
    }

    var externalCLIBackend: AgentBackend = .auto {
        didSet {
            guard !isReloading else { return }
            let sanitized = externalCLIBackend == .off ? .auto : externalCLIBackend
            if sanitized != externalCLIBackend {
                externalCLIBackend = sanitized
                return
            }
            VoiceSettings.setAgentBackend(sanitized)
        }
    }

    var availableAgents: [AgentBackend: String] = [:]
    var isRefreshingAgents = false

    var selectedMLXModelID: String = LocalMLXModel.defaultModel.id {
        didSet {
            guard !isReloading else { return }
            mlxBridge.selectedModelID = selectedMLXModelID
        }
    }

    var mlxIdleUnload: MLXIdleUnload = .fiveMinutes {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setMLXIdleUnloadMinutes(mlxIdleUnload.rawValue)
            Task { await MLXRefiner.shared.idleUnloadSettingChanged() }
        }
    }

    var unloadUnderMemoryPressure = true {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setAutoDowngrade(unloadUnderMemoryPressure)
            MemoryGovernor.shared.settingChanged()
        }
    }

    var memoryPressurePaused = false
    var mlxDisabledByCrash = false

    // MARK: - Updates

    var automaticallyCheckForUpdates = true {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setAutomaticallyCheckForUpdates(automaticallyCheckForUpdates)
            updateStore.syncScheduleWithPreference()
        }
    }

    var automaticallyInstallUpdates = false {
        didSet {
            guard !isReloading else { return }
            VoiceSettings.setAutomaticallyInstallUpdates(automaticallyInstallUpdates)
        }
    }

    /// Monotonic counter bumped whenever the MLX bridge reports status changes so SwiftUI views refresh cleanly.
    var mlxRevision = 0

    @ObservationIgnored
    var onLayoutAffectingChange: (() -> Void)?

    // MARK: - Init

    init(mlxBridge: (any MLXSettingsBridge)? = nil, updateStore: UpdateStore? = nil) {
        self.mlxBridge = mlxBridge ?? LiveMLXSettingsBridge()
        self.updateStore = updateStore ?? .shared
        self.mlxBridge.onChange = { [weak self] in
            self?.syncMLXState()
        }
        reloadFromDefaults()
        installObservers()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    private func installObservers() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(forName: .agentAvailabilityChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.availableAgents = AgentRefiner.available
                }
            })
        observers.append(
            center.addObserver(forName: .rimeStateChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.rimeState = RimeEngine.shared.state
                }
            })
        observers.append(
            center.addObserver(forName: .memoryTierChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.memoryPressurePaused = MemoryGovernor.tier > 0
                }
            })
        observers.append(
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) {
                [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshSystemStatus()
                }
            })
        observers.append(
            center.addObserver(forName: .updateStateChanged, object: updateStore, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.onLayoutAffectingChange?()
                }
            })
    }

    // MARK: - Synchronization

    func reloadFromDefaults() {
        isReloading = true
        defer { isReloading = false }

        modeSwitchKey = VoiceSettings.modeSwitchKey
        modeMemoryPolicy = VoiceSettings.modeMemoryPolicy
        refreshEnglishLayouts()
        chinesePunctuation = VoiceSettings.chinesePunctuation
        autoSpaceCNEN = VoiceSettings.autoSpaceCNEN
        fuzzyPinyin = VoiceSettings.fuzzyPinyin
        pinyinPrediction = VoiceSettings.pinyinPrediction
        showMenuBarIcon = VoiceSettings.showMenuBarIcon
        rimeState = RimeEngine.shared.state

        pushToTalkKey = VoiceSettings.pushToTalkKey
        triggerMode = VoiceSettings.triggerMode
        localeIdentifier = VoiceSettings.localeIdentifier
        appleSpeechModel = AppleSpeechModelChoice(speechEngine: VoiceSettings.speechEngine)

        refinementEngine = VoiceSettings.refinementEngine
        refineMode = VoiceSettings.refineMode
        let storedBackend = VoiceSettings.agentBackend
        externalCLIBackend = storedBackend == .off ? .auto : storedBackend

        selectedMLXModelID = mlxBridge.selectedModelID
        mlxIdleUnload = MLXIdleUnload(rawValue: VoiceSettings.mlxIdleUnloadMinutes) ?? .fiveMinutes
        unloadUnderMemoryPressure = VoiceSettings.autoDowngrade
        memoryPressurePaused = MemoryGovernor.tier > 0
        mlxDisabledByCrash = VoiceSettings.mlxDisabledByCrash
        automaticallyCheckForUpdates = VoiceSettings.automaticallyCheckForUpdates
        automaticallyInstallUpdates = VoiceSettings.automaticallyInstallUpdates
        mlxRevision &+= 1
    }

    func refreshSystemStatus() {
        refreshEnglishLayouts()
        rimeState = RimeEngine.shared.state
        microphoneStatus = MicrophonePermission.status
        speechDataInstalling = VoiceAssets.isInstalling
        customVocabularyCount = AppPaths.customVocabulary().count
        availableAgents = AgentRefiner.available.isEmpty ? AgentRefiner.discoverSync() : AgentRefiner.available
        memoryPressurePaused = MemoryGovernor.tier > 0
        mlxDisabledByCrash = VoiceSettings.mlxDisabledByCrash
        refreshSpeechDataStatus()
    }

    private func refreshEnglishLayouts() {
        var choices = KeyboardLayout.choices
        let current = KeyboardLayout.english
        if !choices.contains(where: { $0.id == current }) {
            choices.insert((id: current, name: "ABC"), at: 0)
        }
        englishLayoutChoices = choices
        englishLayoutID = current
    }

    func refreshSpeechDataStatus() {
        let locales = VoiceSettings.recognition(hint: nil).locales
        let model = appleSpeechModel.speechEngine == .apple ? SpeechModel.speech : SpeechModel.dictation
        speechDataInstalling = VoiceAssets.isInstalling
        Task {
            let ready = await VoiceAssets.areInstalled(locales: locales, model: model)
            await MainActor.run {
                self.speechDataReady = ready
                self.speechDataInstalling = VoiceAssets.isInstalling
            }
        }
    }

    private func syncMLXState() {
        let wasReloading = isReloading
        isReloading = true
        selectedMLXModelID = mlxBridge.selectedModelID
        memoryPressurePaused = MemoryGovernor.tier > 0
        mlxDisabledByCrash = VoiceSettings.mlxDisabledByCrash
        isReloading = wasReloading
        mlxRevision &+= 1
    }

    // MARK: - Actions

    var mlxModels: [MLXModelInfo] { mlxBridge.models }

    func mlxStatus(for modelID: String) -> MLXModelStatus {
        _ = mlxRevision
        return mlxBridge.status(for: modelID)
    }

    func selectMLXModel(_ modelID: String) {
        selectedMLXModelID = modelID
    }

    func downloadMLXModel(_ modelID: String) {
        mlxBridge.download(modelID: modelID)
    }

    func cancelMLXDownload(_ modelID: String) {
        mlxBridge.cancelDownload(modelID: modelID)
    }

    func loadMLXModel(_ modelID: String) {
        mlxBridge.load(modelID: modelID)
    }

    func offloadMLXModel(_ modelID: String) {
        mlxBridge.offload(modelID: modelID)
    }

    func removeMLXModel(_ modelID: String) {
        mlxBridge.remove(modelID: modelID)
    }

    func openModelPage(_ model: MLXModelInfo) {
        NSWorkspace.shared.open(model.modelPageURL)
    }

    func openRimeFolder() {
        NSWorkspace.shared.open(AppPaths.userDataDir)
    }

    func redeployRime() {
        RimeEngine.shared.redeploy()
        rimeState = RimeEngine.shared.state
    }

    func fixMicrophone() {
        if microphoneStatus == .notDetermined {
            MicrophonePermission.request { [weak self] status in
                self?.microphoneStatus = status
            }
        } else {
            MicrophonePermission.openSettings()
        }
    }

    func downloadSpeechData() {
        speechDataFailed = false
        speechDataInstalling = true
        let locales = VoiceSettings.recognition(hint: nil).locales
        let model = appleSpeechModel.speechEngine == .apple ? SpeechModel.speech : SpeechModel.dictation
        VoiceAssets.install(locales: locales, model: model) { [weak self] result in
            guard let self else { return }
            self.speechDataInstalling = false
            if case .failure(let error) = result {
                Log.app.error("speech data install failed: \(error.message, privacy: .public)")
                self.speechDataFailed = true
            }
            self.speechDataReady = nil
            self.refreshSpeechDataStatus()
        }
    }

    func openVocabularyFile() {
        let url = AppPaths.ensureVocabularyFile()
        NSWorkspace.shared.open(url)
    }

    func refreshAgents() {
        guard !isRefreshingAgents else { return }
        isRefreshingAgents = true
        Task {
            let found = await AgentRefiner.shared.refreshAvailability()
            await MainActor.run {
                self.availableAgents = found
                self.isRefreshingAgents = false
            }
        }
    }

    // MARK: - Updates & Links

    var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "2.0.0"
    }

    var appBuildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
    }

    func checkForUpdates() {
        Task {
            await updateStore.checkNow(userInitiated: true)
        }
    }

    func installUpdate(_ release: UpdateClient.Release) {
        updateStore.installAndRelaunch(release)
    }

    func cancelUpdateInstall() {
        updateStore.cancelInstall()
    }

    func skipUpdate(_ release: UpdateClient.Release) {
        updateStore.skipVersion(release.version)
    }

    func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    /// Concrete CLI choices for the External CLI backend picker (excludes `.off`).
    static let externalCLIChoices: [AgentBackend] = [.auto, .claude, .codex, .agy]
}
