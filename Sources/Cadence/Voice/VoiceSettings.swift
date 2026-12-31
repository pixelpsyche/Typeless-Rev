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
    static let whisperOffloadedKey = "whisperOffloaded"

    static let agentBackendKey = "agentBackend"
    static let refineModeKey = "refineMode"
    static let modeSwitchKeyKey = "modeSwitchKey"
    static let modeMemoryPolicyKey = "modeMemoryPolicy"
    static let chinesePunctuationKey = "chinesePunctuation"
    static let autoSpaceCNENKey = "autoSpaceCNEN"
    static let fuzzyPinyinKey = "fuzzyPinyin"
    static let pinyinPredictionKey = "pinyinPrediction"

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

    /// Which recognizer writes the final text. With Whisper, Apple's recognizer runs alongside it
    /// to show live marked text and fall back if Whisper is not loaded or times out.
    enum SpeechEngine: String, CaseIterable {
        case dictation, apple, whisper

        var title: String {
            switch self {
            case .dictation: return "Apple Dictation (F5)"
            case .apple: return "Apple Speech"
            case .whisper: return "Whisper (large-v3-turbo)"
            }
        }
    }

    static var speechEngine: SpeechEngine {
        UserDefaults.standard.string(forKey: speechEngineKey).flatMap(SpeechEngine.init(rawValue:)) ?? .dictation
    }

    static func setSpeechEngine(_ engine: SpeechEngine) {
        UserDefaults.standard.set(engine.rawValue, forKey: speechEngineKey)
    }

    /// The Apple recognizer that runs, whichever engine writes the final text.
    static var speechModel: SpeechModel {
        speechEngine == .apple ? .speech : .dictation
    }

    static var whisperOffloaded: Bool {
        UserDefaults.standard.bool(forKey: whisperOffloadedKey)
    }

    static func setWhisperOffloaded(_ offloaded: Bool) {
        UserDefaults.standard.set(offloaded, forKey: whisperOffloadedKey)
    }

    static var autoDowngrade: Bool {
        UserDefaults.standard.object(forKey: autoDowngradeKey) as? Bool ?? true
    }

    static func setAutoDowngrade(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: autoDowngradeKey)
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
}
