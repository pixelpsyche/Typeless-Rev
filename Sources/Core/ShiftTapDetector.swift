import AppKit

/// Keys the user can choose to toggle between English and Chinese (Pinyin) modes.
public enum ModeSwitchKey: String, CaseIterable, Sendable {
    case capsLock
    case leftShiftTap
    case capsLockAndLeftShift
    case rightShiftTap

    public var title: String {
        switch self {
        case .capsLock: return "Caps Lock (中/英)"
        case .leftShiftTap: return "Left Shift (Tap)"
        case .capsLockAndLeftShift: return "Caps Lock or Left Shift (Tap)"
        case .rightShiftTap: return "Right Shift (Tap)"
        }
    }

    public var usesCapsLock: Bool {
        self == .capsLock || self == .capsLockAndLeftShift
    }

    public var shiftSide: ShiftSide? {
        switch self {
        case .leftShiftTap, .capsLockAndLeftShift: return .left
        case .rightShiftTap: return .right
        case .capsLock: return nil
        }
    }
}

public enum ShiftSide: Equatable, Sendable {
    case left
    case right

    public var keyCode: UInt16 {
        switch self {
        case .left: return 56
        case .right: return 60
        }
    }

    public var deviceBit: UInt {
        switch self {
        case .left: return 0x02
        case .right: return 0x04
        }
    }
}

/// Detects a clean tap on Left Shift or Right Shift (press and quick release with no other key
/// or modifier in between) so Shift+letter typing and shortcuts are never hijacked.
public struct ShiftTapDetector {
    /// Releases after this duration count as holding Shift, not tapping.
    public static let tapWindow: TimeInterval = 0.35
    private static let deviceBits: UInt = 0x20FF

    public var side: ShiftSide
    private var pressedAt: TimeInterval?

    public init(side: ShiftSide) {
        self.side = side
    }

    /// Processes a `flagsChanged` event. Returns true on a clean tap release.
    public mutating func flagsChanged(keyCode: UInt16, flags: NSEvent.ModifierFlags, at time: TimeInterval) -> Bool {
        // Any other modifier (Command, Option, Control, Caps Lock, or the opposite Shift) cancels a pending tap.
        let forbidden: NSEvent.ModifierFlags = [.command, .option, .control]
        if !flags.isDisjoint(with: forbidden) {
            pressedAt = nil
            return false
        }

        guard keyCode == side.keyCode else {
            // Opposite Shift or another modifier changed state: cancel pending tap.
            if pressedAt != nil { pressedAt = nil }
            return false
        }

        let hasDeviceBits = flags.rawValue & Self.deviceBits != 0
        let targetDown = hasDeviceBits ? (flags.rawValue & side.deviceBit != 0) : flags.contains(.shift)

        if targetDown {
            // If another Shift is already down alongside ours, cancel.
            if hasDeviceBits {
                let otherBit = side == .left ? ShiftSide.right.deviceBit : ShiftSide.left.deviceBit
                if flags.rawValue & otherBit != 0 {
                    pressedAt = nil
                    return false
                }
            }
            if pressedAt == nil { pressedAt = time }
            return false
        } else {
            defer { pressedAt = nil }
            guard let pressedAt else { return false }
            return time - pressedAt <= Self.tapWindow
        }
    }

    /// Any regular key press while Shift is held means the user typed a capital/shortcut, not a tap.
    public mutating func interrupt() {
        pressedAt = nil
    }

    public mutating func reset() {
        pressedAt = nil
    }
}
