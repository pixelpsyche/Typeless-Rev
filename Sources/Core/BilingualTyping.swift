import AppKit

/// Tracks an uppercase-initiated English word/identifier typed inside Chinese mode (`GitHub`,
/// `SwiftUI`, `README.md`, `HTTP/2`).
///
/// Once Shift+letter begins an English token, lowercase follow-up characters stay English until
/// whitespace, sentence punctuation, navigation, or deleting back past the first letter.
public struct InlineEnglishRun {
    public private(set) var isActive = false
    public private(set) var length = 0

    private static let backspaceKeyCode: UInt16 = 51
    private static let continueCharacters: Set<Character> = ["_", "-", ".", "'", "/", "+"]

    public init() {}

    public mutating func begin() {
        isActive = true
        length = 1
    }

    public mutating func reset() {
        isActive = false
        length = 0
    }

    /// Processes a keyDown event while active. Returns true if the key stays in inline English
    /// and should pass directly to the host app; returns false if the run has ended and the key
    /// should be handled normally (by Rime / punctuation).
    public mutating func handleKeyDown(
        keyCode: UInt16,
        characters: String?,
        flags: NSEvent.ModifierFlags
    ) -> Bool {
        guard isActive else { return false }

        if !flags.isDisjoint(with: [.command, .control, .option]) {
            reset()
            return false
        }

        if keyCode == Self.backspaceKeyCode {
            if length > 1 {
                length -= 1
                return true
            } else {
                // Deleting the final character still goes to the host app, and exits the run.
                reset()
                return true
            }
        }

        guard let characters, characters.count == 1, let ch = characters.first, ch.isASCII else {
            reset()
            return false
        }

        if ch.isLetter || ch.isNumber || Self.continueCharacters.contains(ch) {
            length += 1
            return true
        }

        reset()
        return false
    }
}

/// Punctuation behavior while in Chinese (Pinyin) mode.
public enum ChinesePunctuationStyle: String, CaseIterable, Sendable {
    case ascii
    case chinese

    public var title: String {
        switch self {
        case .ascii: return "ASCII (.,?!)"
        case .chinese: return "Chinese (。，？！)"
        }
    }
}

/// Maps ASCII punctuation keys to full-width Chinese punctuation when enabled, while keeping
/// decimal dots and time colons ASCII directly after digits (`3.14`, `10:30`).
public struct BilingualPunctuation {
    private var doubleQuoteOpen = true
    private var singleQuoteOpen = true

    public init() {}

    public mutating func reset() {
        doubleQuoteOpen = true
        singleQuoteOpen = true
    }

    public mutating func map(_ character: Character, previousCharacter: Character?) -> String? {
        if let prev = previousCharacter, prev.isASCII, prev.isNumber, character == "." || character == ":" {
            return String(character)
        }
        switch character {
        case ",": return "，"
        case ".": return "。"
        case "?": return "？"
        case "!": return "！"
        case ";": return "；"
        case ":": return "："
        case "\\": return "、"
        case "(": return "（"
        case ")": return "）"
        case "<": return "《"
        case ">": return "》"
        case "[": return "【"
        case "]": return "】"
        case "~": return "～"
        case "^": return "……"
        case "$": return "￥"
        case "\"":
            defer { doubleQuoteOpen.toggle() }
            return doubleQuoteOpen ? "“" : "”"
        case "'":
            defer { singleQuoteOpen.toggle() }
            return singleQuoteOpen ? "‘" : "’"
        default:
            return nil
        }
    }
}

/// Optional spacing helper at Chinese/Latin boundaries for typed commits.
public enum AutoSpace {
    public static func isHan(_ c: Character) -> Bool {
        c.unicodeScalars.contains { $0.properties.isIdeographic }
    }

    public static func isLatinWord(_ c: Character) -> Bool {
        c.isASCII && (c.isLetter || c.isNumber)
    }

    public static func needsSpace(previous: Character?, inserting: String) -> Bool {
        guard let previous, let first = inserting.first else { return false }
        return (isHan(previous) && isLatinWord(first)) || (isLatinWord(previous) && isHan(first))
    }

    public static func padded(_ inserting: String, previous: Character?) -> String {
        needsSpace(previous: previous, inserting: inserting) ? " " + inserting : inserting
    }
}
