import Foundation
import Testing
import CadenceCore

/// Preedits, selections and carets below are what librime reports for these inputs.
@Suite struct UnconvertedTailTests {
    private func commitsLetters(_ preedit: String, _ location: Int, _ length: Int, caret: Int? = nil) -> Bool {
        UnconvertedTail.spaceCommitsLetters(
            preedit: preedit, selection: NSRange(location: location, length: length),
            caret: caret ?? preedit.utf16.count)
    }

    @Test func testEnglishWordsLeaveATail() {
        #expect(commitsLetters("pinging", 0, 4))  // 平 + "ing"
        #expect(commitsLetters("ping ging", 0, 6))  // 苹果 + "ing"
        #expect(commitsLetters("github", 0, 1))  // 个 + "ithub"
    }

    @Test func testPinyinIsCoveredWhole() {
        #expect(!(commitsLetters("ping", 0, 4)))
        #expect(!(commitsLetters("ni hao", 0, 6)))
        #expect(!(commitsLetters("ni hao m", 0, 8)))
        #expect(!(commitsLetters("jin tian tian qi bu cuo", 0, 23)))
    }

    @Test func testPartialConversionOnPurposeIsLeftToRime() {
        // A candidate already picked: 平 is confirmed, "ing" composing.
        #expect(!(commitsLetters("平ing", 1, 3)))
        // The caret moved left to convert a part.
        #expect(!(commitsLetters("ni haoshijie", 0, 2, caret: 2)))
    }

    @Test func testNothingToDecide() {
        #expect(!(commitsLetters("", 0, 0)))
        #expect(!(commitsLetters("abc", 0, 0)))
    }
}
