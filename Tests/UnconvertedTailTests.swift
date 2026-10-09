import XCTest

/// Preedits, selections and carets below are what librime reports for these inputs.
final class UnconvertedTailTests: XCTestCase {
    private func commitsLetters(_ preedit: String, _ location: Int, _ length: Int, caret: Int? = nil) -> Bool {
        UnconvertedTail.spaceCommitsLetters(
            preedit: preedit, selection: NSRange(location: location, length: length),
            caret: caret ?? preedit.utf16.count)
    }

    func testEnglishWordsLeaveATail() {
        XCTAssertTrue(commitsLetters("pinging", 0, 4))  // 平 + "ing"
        XCTAssertTrue(commitsLetters("ping ging", 0, 6))  // 苹果 + "ing"
        XCTAssertTrue(commitsLetters("github", 0, 1))  // 个 + "ithub"
    }

    func testPinyinIsCoveredWhole() {
        XCTAssertFalse(commitsLetters("ping", 0, 4))
        XCTAssertFalse(commitsLetters("ni hao", 0, 6))
        XCTAssertFalse(commitsLetters("ni hao m", 0, 8))
        XCTAssertFalse(commitsLetters("jin tian tian qi bu cuo", 0, 23))
    }

    func testPartialConversionOnPurposeIsLeftToRime() {
        // A candidate already picked: 平 is confirmed, "ing" composing.
        XCTAssertFalse(commitsLetters("平ing", 1, 3))
        // The caret moved left to convert a part.
        XCTAssertFalse(commitsLetters("ni haoshijie", 0, 2, caret: 2))
    }

    func testNothingToDecide() {
        XCTAssertFalse(commitsLetters("", 0, 0))
        XCTAssertFalse(commitsLetters("abc", 0, 0))
    }
}
