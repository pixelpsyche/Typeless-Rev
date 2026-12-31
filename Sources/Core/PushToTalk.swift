import AppKit

/// Keys that can start dictation. Right-hand modifiers only: the left ones are part of too many
/// shortcuts. Or the dictation key (the microphone on F5), which `DictationKeyRemap` turns into
/// F18 so the system's own dictation leaves it alone.
public enum PushToTalkKey: String, CaseIterable, Sendable {
    case rightOption
    case rightControl
    case rightCommand
    case dictationKey

    /// F5 as a plain function key (with fn, or with "Use F1, F2, etc. keys as standard function keys").
    public static let f5KeyCode: UInt16 = 96
    /// What the remapped microphone key sends.
    public static let f18KeyCode: UInt16 = 79

    public var keyCode: UInt16 {
        switch self {
        case .rightOption: return 61
        case .rightControl: return 62
        case .rightCommand: return 54
        case .dictationKey: return Self.f18KeyCode
        }
    }

    /// Modifiers arrive as `flagsChanged`; the dictation key as key down and up.
    public var isModifier: Bool { self != .dictationKey }

    public func matches(keyCode: UInt16) -> Bool {
        self == .dictationKey ? keyCode == Self.f18KeyCode || keyCode == Self.f5KeyCode : keyCode == self.keyCode
    }

    public var title: String {
        switch self {
        case .rightOption: return "Right Option"
        case .rightControl: return "Right Control"
        case .rightCommand: return "Right Command"
        case .dictationKey: return "Dictation Key (F5)"
        }
    }

    /// The device-dependent bit (`NX_DEVICER*KEYMASK`) for this key alone, which tells it apart
    /// from its left-hand twin.
    public var deviceBit: UInt {
        switch self {
        case .rightOption: return 0x40
        case .rightControl: return 0x2000
        case .rightCommand: return 0x10
        case .dictationKey: return 0
        }
    }

    public var flag: NSEvent.ModifierFlags {
        switch self {
        case .rightOption: return .option
        case .rightControl: return .control
        case .rightCommand: return .command
        case .dictationKey: return []
        }
    }
}

/// How the key starts and stops dictation.
public enum TriggerMode: String, CaseIterable, Sendable {
    /// Talk while the key is held.
    case hold
    /// Like the system's F5: one press starts, the next one stops.
    case toggle

    public var title: String {
        switch self {
        case .hold: return "Hold to Talk"
        case .toggle: return "Press to Start and Stop"
        }
    }
}

public enum PushToTalkEvent: Equatable, Sendable {
    case press
    case release
}

/// Turns `flagsChanged` events into press/release of the push-to-talk key.
///
/// The key's own device bit says whether it is down. Each event is read as a state, never as a
/// toggle: some apps (e.g. Chromium browsers) deliver the press twice, and a toggle read
/// the second copy as a release, ending dictation a few milliseconds after it started. Events
/// without device bits fall back to the modifier flag, which the left-hand twin can also set.
public struct PushToTalkDetector {
    /// Every `NX_DEVICE*KEYMASK` bit: left and right Control, Shift, Command and Option.
    private static let deviceBits: UInt = 0x20FF

    public var key: PushToTalkKey
    public private(set) var isDown = false

    public init(key: PushToTalkKey) {
        self.key = key
    }

    public mutating func flagsChanged(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> PushToTalkEvent? {
        guard key.isModifier, keyCode == key.keyCode else { return nil }
        let down =
            flags.rawValue & Self.deviceBits != 0
            ? flags.rawValue & key.deviceBit != 0
            : flags.contains(key.flag)
        guard down != isDown else { return nil }
        isDown = down
        return down ? .press : .release
    }

    /// The dictation key going down. Auto-repeat while it is held is not a new press.
    public mutating func keyDown(keyCode: UInt16) -> PushToTalkEvent? {
        guard !key.isModifier, key.matches(keyCode: keyCode), !isDown else { return nil }
        isDown = true
        return .press
    }

    public mutating func keyUp(keyCode: UInt16) -> PushToTalkEvent? {
        guard !key.isModifier, key.matches(keyCode: keyCode), isDown else { return nil }
        isDown = false
        return .release
    }

    /// Forgets a held key, for example when focus moves away before the release arrives.
    public mutating func reset() {
        isDown = false
    }
}

/// Toggle mode with a modifier key: only a tap counts, a quick press and release with no other key
/// in between, so Right Command + C stays a shortcut and never starts dictation.
public struct ModifierTap {
    /// Held longer than this, the press was not a tap.
    public static let maximum: TimeInterval = 0.5

    private var pressedAt: TimeInterval?

    public init() {}

    public mutating func press(at time: TimeInterval) {
        pressedAt = time
    }

    /// Another key while the modifier is down: it is part of a shortcut.
    public mutating func interrupt() {
        pressedAt = nil
    }

    /// True when this release completes a tap.
    public mutating func release(at time: TimeInterval) -> Bool {
        defer { pressedAt = nil }
        guard let pressedAt else { return false }
        return time - pressedAt <= Self.maximum
    }
}
