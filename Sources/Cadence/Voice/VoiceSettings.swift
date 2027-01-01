import CadenceCore
import Foundation

/// Preferences stored in `UserDefaults` and edited from the menu bar.
/// (`defaults write com.nyaaorick.inputmethod.Cadence <key> <value>`)
enum VoiceSettings {
    /// Languages offered in the menu: (identifier, name).
    static let localeChoices: [(id: String, name: String)] = [
        ("zh-CN", "Chinese (Mainland)"), ("zh-TW", "Chinese (Taiwan)"), ("zh-HK", "Chinese (Hong Kong)"),
        ("en-US", "English (US)"), ("en-GB", "English (UK)"),
        ("ja-JP", "Japanese"), ("ko-KR", "Korean"),
        ("fr-FR", "French"), ("de-DE", "German"), ("es-ES", "Spanish"),
    ]

    static let autoDetect = "auto"

    static let localeKey = "speechLocale"
    static let pushToTalkKeyKey = "pushToTalkKey"
    static let triggerModeKey = "triggerMode"
    static let speechEngineKey = "speechEngine"
    static let autoDowngradeKey = "autoDowngrade"

    static let refinementEngineKey = "refinementEngine"
    static let mlxModelKey = "mlxModel"
    static let mlxOffloadedKey = "mlxOffloaded"
    static let mlxIdleUnloadMinutesKey = "mlxIdleUnloadMinutes"
    static let mlxCrashesKey = "mlxCrashes"
    static let mlxDisabledByCrashKey = "mlxDisabledByCrash"

    static let agentBackendKey = "agentBackend"
    static let refineModeKey = "refineMode"
    static let modeSwitchKeyKey = "modeSwitchKey"
    static let modeMemoryPolicyKey = "modeMemoryPolicy"
    static let chinesePunctuationKey = "chinesePunctuation"
    static let autoSpaceCNENKey = "autoSpaceCNEN"
    static let fuzzyPinyinKey = "fuzzyPinyin"
    static let pinyinPredictionKey = "pinyinPrediction"
    static let showMenuBarIconKey = "showMenuBarIcon"
    static let automaticallyCheckForUpdatesKey = "automaticallyCheckForUpdates"
    static let automaticallyInstallUpdatesKey = "automaticallyInstallUpdates"

    /// Choices for automatic MLX model unload after idle (`0` = never).
    static let idleUnloadChoices: [(minutes: Int, title: String)] = [
        (0, "Never"),
        (2, "After 2 Minutes"),
        (5, "After 5 Minutes"),
        (15, "After 15 Minutes"),
        (30, "After 30 Minutes"),
    ]

    /// Toggle mode ends an utterance after this long without speech.
    static let toggleSilenceTimeout: Duration = .seconds(30)

    /// Dual-track English + Mandarin auto-detection when `speechLocale == "auto"`.
    static func recognition(hint: SpeechLanguage?) -> Recognition {
        guard localeIdentifier == autoDetect else { return .fixed(Locale(identifier: localeIdentifier)) }
        return .auto(hint: hint)
    }

    static var localeIdentifier: String {
        UserDefaults.standard.string(forKey: localeKey) ?? autoDetect
    }

    static func setLocale(_ identifier: String) {
        UserDefaults.standard.set(identifier, forKey: localeKey)
    }

    static var pushToTalkKey: PushToTalkKey {
        UserDefaults.standard.string(forKey: pushToTalkKeyKey).flatMap(PushToTalkKey.init(rawValue:))
            ?? .rightOption
    }

    static func setPushToTalkKey(_ key: PushToTalkKey) {
        UserDefaults.standard.set(key.rawValue, forKey: pushToTalkKeyKey)
    }

    static var triggerMode: TriggerMode {
        UserDefaults.standard.string(forKey: triggerModeKey).flatMap(TriggerMode.init(rawValue:)) ?? .toggle
    }

    static func setTriggerMode(_ mode: TriggerMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: triggerModeKey)
    }

    /// Apple native on-device speech engines (no third-party ASR loaded in-process).
    enum SpeechEngine: String, CaseIterable {
        case apple, dictation

        var title: String {
            switch self {
            case .apple: return "Apple Speech (Recommended)"
            case .dictation: return "Apple Dictation (F5)"
            }
        }
    }

    static var speechEngine: SpeechEngine {
        UserDefaults.standard.string(forKey: speechEngineKey).flatMap(SpeechEngine.init(rawValue:)) ?? .apple
    }

    static func setSpeechEngine(_ engine: SpeechEngine) {
        UserDefaults.standard.set(engine.rawValue, forKey: speechEngineKey)
    }

    /// The Apple recognizer that runs for voice dictation.
    static var speechModel: SpeechModel {
        speechEngine == .apple ? .speech : .dictation
    }

    static var autoDowngrade: Bool {
        UserDefaults.standard.object(forKey: autoDowngradeKey) as? Bool ?? true
    }

    static func setAutoDowngrade(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoDowngradeKey)
    }

    // MARK: - Refinement Engine & Local MLX

    static var refinementEngine: RefinementEngine {
        UserDefaults.standard.string(forKey: refinementEngineKey).flatMap(RefinementEngine.init(rawValue:))
            ?? .localMLX
    }

    static func setRefinementEngine(_ engine: RefinementEngine) {
        UserDefaults.standard.set(engine.rawValue, forKey: refinementEngineKey)
    }

    static var mlxModel: LocalMLXModel {
        UserDefaults.standard.string(forKey: mlxModelKey).flatMap(LocalMLXModel.init(rawValue:))
            ?? LocalMLXModel.defaultModel
    }

    static func setMLXModel(_ model: LocalMLXModel) {
        UserDefaults.standard.set(model.rawValue, forKey: mlxModelKey)
    }

    static var mlxOffloaded: Bool {
        UserDefaults.standard.bool(forKey: mlxOffloadedKey)
    }

    static func setMLXOffloaded(_ offloaded: Bool) {
        UserDefaults.standard.set(offloaded, forKey: mlxOffloadedKey)
    }

    /// Idle minutes before automatically unloading MLX weights and clearing GPU cache (`0` = never).
    static var mlxIdleUnloadMinutes: Int {
        guard let stored = UserDefaults.standard.object(forKey: mlxIdleUnloadMinutesKey) as? Int else {
            return 5
        }
        return max(0, stored)
    }

    static func setMLXIdleUnloadMinutes(_ minutes: Int) {
        UserDefaults.standard.set(max(0, minutes), forKey: mlxIdleUnloadMinutesKey)
    }

    static var mlxCrashes: Int {
        UserDefaults.standard.integer(forKey: mlxCrashesKey)
    }

    static func setMLXCrashes(_ count: Int) {
        UserDefaults.standard.set(max(0, count), forKey: mlxCrashesKey)
    }

    static var mlxDisabledByCrash: Bool {
        UserDefaults.standard.bool(forKey: mlxDisabledByCrashKey)
    }

    static func setMLXDisabledByCrash(_ disabled: Bool) {
        UserDefaults.standard.set(disabled, forKey: mlxDisabledByCrashKey)
    }

    // MARK: - External CLI Agent Refinement

    static var agentBackend: AgentBackend {
        UserDefaults.standard.string(forKey: agentBackendKey).flatMap(AgentBackend.init(rawValue:)) ?? .auto
    }

    static func setAgentBackend(_ backend: AgentBackend) {
        UserDefaults.standard.set(backend.rawValue, forKey: agentBackendKey)
    }

    static var refineMode: RefineMode {
        UserDefaults.standard.string(forKey: refineModeKey).flatMap(RefineMode.init(rawValue:)) ?? .polish
    }

    static func setRefineMode(_ mode: RefineMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: refineModeKey)
    }

    static func agentModelOverride(for backend: AgentBackend) -> String? {
        UserDefaults.standard.string(forKey: "agentModel_\(backend.rawValue)")
    }

    static func setAgentModelOverride(_ model: String?, for backend: AgentBackend) {
        if let model, !model.isEmpty {
            UserDefaults.standard.set(model, forKey: "agentModel_\(backend.rawValue)")
        } else {
            UserDefaults.standard.removeObject(forKey: "agentModel_\(backend.rawValue)")
        }
    }

    static func agentPathOverride(for backend: AgentBackend) -> String? {
        UserDefaults.standard.string(forKey: "agentPath_\(backend.rawValue)")
    }

    // MARK: - Bilingual Typing

    static var modeSwitchKey: ModeSwitchKey {
        UserDefaults.standard.string(forKey: modeSwitchKeyKey).flatMap(ModeSwitchKey.init(rawValue:)) ?? .capsLock
    }

    static func setModeSwitchKey(_ key: ModeSwitchKey) {
        UserDefaults.standard.set(key.rawValue, forKey: modeSwitchKeyKey)
    }

    static var modeMemoryPolicy: ModeMemoryPolicy {
        UserDefaults.standard.string(forKey: modeMemoryPolicyKey).flatMap(ModeMemoryPolicy.init(rawValue:)) ?? .perApp
    }

    static func setModeMemoryPolicy(_ policy: ModeMemoryPolicy) {
        UserDefaults.standard.set(policy.rawValue, forKey: modeMemoryPolicyKey)
    }

    static var chinesePunctuation: ChinesePunctuationStyle {
        UserDefaults.standard.string(forKey: chinesePunctuationKey).flatMap(ChinesePunctuationStyle.init(rawValue:))
            ?? .ascii
    }

    static func setChinesePunctuation(_ style: ChinesePunctuationStyle) {
        UserDefaults.standard.set(style.rawValue, forKey: chinesePunctuationKey)
    }

    static var autoSpaceCNEN: Bool {
        UserDefaults.standard.bool(forKey: autoSpaceCNENKey)
    }

    static func setAutoSpaceCNEN(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoSpaceCNENKey)
    }

    static var fuzzyPinyin: Bool {
        UserDefaults.standard.object(forKey: fuzzyPinyinKey) as? Bool
            ?? PinyinPreferences.default.fuzzyPinyin
    }

    static func setFuzzyPinyin(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: fuzzyPinyinKey)
    }

    static var pinyinPrediction: Bool {
        UserDefaults.standard.object(forKey: pinyinPredictionKey) as? Bool
            ?? PinyinPreferences.default.pinyinPrediction
    }

    static func setPinyinPrediction(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: pinyinPredictionKey)
    }

    /// Whether to show an additional standalone menu bar tray icon. Defaults to `false` so
    /// Cadence lives cleanly inside macOS's native Input Source menu without taking extra tray space.
    static var showMenuBarIcon: Bool {
        UserDefaults.standard.bool(forKey: showMenuBarIconKey)
    }

    static func setShowMenuBarIcon(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: showMenuBarIconKey)
    }

    // MARK: - Software Updates

    static var automaticallyCheckForUpdates: Bool {
        UserDefaults.standard.object(forKey: automaticallyCheckForUpdatesKey) as? Bool ?? true
    }

    static func setAutomaticallyCheckForUpdates(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: automaticallyCheckForUpdatesKey)
    }

    static var automaticallyInstallUpdates: Bool {
        UserDefaults.standard.object(forKey: automaticallyInstallUpdatesKey) as? Bool ?? false
    }

    static func setAutomaticallyInstallUpdates(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: automaticallyInstallUpdatesKey)
    }
}
