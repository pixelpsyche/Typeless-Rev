import Foundation

/// Decides when Space should commit the typed letters instead of the top candidate.
///
/// Rime converts the longest prefix it can read as pinyin and leaves the rest composing: Space on
/// "pinging" commits 平 and keeps "ing", which then gets a candidate box of its own, and the next
/// Space converts that too. An English word typed in Chinese mode could only be rescued with Return.
/// So when the top candidate stops short of the end of what was typed, the input is not pinyin, and
/// Space commits it as typed.
enum UnconvertedTail {
    /// `selection` and `caret` are UTF-16 offsets into `preedit`, as `RimeComposition` gives them.
    ///
    /// Only for untouched input: nothing confirmed yet (the highlighted segment starts at 0) and
    /// the caret still at the end. Moving the caret or picking a candidate is partial conversion on
    /// purpose, and Space then keeps Rime's meaning.
    static func spaceCommitsLetters(preedit: String, selection: NSRange, caret: Int) -> Bool {
        let length = preedit.utf16.count
        guard length > 0, selection.location == 0, selection.length > 0, caret == length else { return false }
        return NSMaxRange(selection) < length
    }
}
