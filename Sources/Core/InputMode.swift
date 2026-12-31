import Foundation

/// The two states of the input method. English is a true pass-through;
/// Chinese is Simplified Pinyin + inline bilingual input through Rime.
public enum InputMode: String, Equatable, Sendable {
    case english
    case chinese

    public mutating func toggle() {
        self = self == .english ? .chinese : .english
    }

    /// Shown briefly as a compact floating pill after the user switches.
    public var announcement: String {
        switch self {
        case .english: return "EN  English"
        case .chinese: return "中  Pinyin"
        }
    }

    /// Compact 1-2 character badge for menu status lines.
    public var shortBadge: String {
        switch self {
        case .english: return "EN"
        case .chinese: return "中"
        }
    }

    /// Descriptive label for the menu bar.
    public var menuLabel: String {
        switch self {
        case .english: return "English"
        case .chinese: return "中文 (Pinyin)"
        }
    }

    /// The Caps Lock key, which is the 中/英 key on a Mac sold in China: a press switches the
    /// language. Shift with it is the real Caps Lock.
    public static let switchKeyCode: UInt16 = 57
}
