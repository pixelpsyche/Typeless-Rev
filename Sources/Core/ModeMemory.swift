import Foundation

/// How Cadence chooses English vs. Chinese mode when a field gains focus.
public enum ModeMemoryPolicy: String, CaseIterable, Sendable {
    case perApp
    case alwaysEnglish
    case global

    public var title: String {
        switch self {
        case .perApp: return "Remember Per App"
        case .alwaysEnglish: return "Always Start in English"
        case .global: return "Keep Global Mode"
        }
    }
}

/// Remembers the user's preferred input mode per host application and globally.
///
/// Code editors and terminals default to English on first visit even under `perApp`, and
/// only explicit user switches update the remembered mode (so temporary password-field
/// fallbacks never overwrite an app's preference).
public struct ModeMemory {
    private var perApp: [String: InputMode] = [:]
    public private(set) var globalMode: InputMode = .english

    public init() {}

    /// Computes the initial mode when a controller activates for `bundleID`.
    public mutating func initialMode(
        for bundleID: String?,
        policy: ModeMemoryPolicy,
        currentControllerMode: InputMode,
        focusBounce: inout FocusBounce,
        at time: TimeInterval
    ) -> InputMode {
        switch policy {
        case .alwaysEnglish:
            return focusBounce.modeOnActivation(current: currentControllerMode, at: time)
        case .global:
            _ = focusBounce.modeOnActivation(current: currentControllerMode, at: time)
            return globalMode
        case .perApp:
            let bounced = focusBounce.modeOnActivation(current: currentControllerMode, at: time)
            guard let bundleID else { return bounced }
            if let remembered = perApp[bundleID] { return remembered }
            if AppStyle.forApp(bundleID) == .code { return .english }
            return .english
        }
    }

    /// Records an explicit user mode switch.
    public mutating func record(mode: InputMode, for bundleID: String?) {
        globalMode = mode
        if let bundleID, !bundleID.isEmpty {
            perApp[bundleID] = mode
        }
    }

    public func rememberedMode(for bundleID: String) -> InputMode? {
        perApp[bundleID]
    }
}
