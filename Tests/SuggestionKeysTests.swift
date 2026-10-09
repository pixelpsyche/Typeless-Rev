import XCTest

final class SuggestionKeysTests: XCTestCase {
    private func reaches(_ keycode: Int32, mask: Int32 = 0, count: Int = 5) -> Bool {
        SuggestionKeys.reachSuggestions(RimeKeyEvent(keycode: keycode, mask: mask), count: count)
    }

    func testLettersNumbersAndEscapeReachThem() {
        XCTAssertTrue(reaches(0x61))  // a
        XCTAssertTrue(reaches(0x7a))  // z
        XCTAssertTrue(reaches(0x31))  // 1
        XCTAssertTrue(reaches(0x35))  // 5
        XCTAssertTrue(reaches(0xff1b))  // Escape
        XCTAssertTrue(reaches(0x61, mask: RimeModifier.lock))
    }

    func testOtherKeysDismissThemFirst() {
        XCTAssertFalse(reaches(0x20))  // Space
        XCTAssertFalse(reaches(0xff0d))  // Return
        XCTAssertFalse(reaches(0xff08))  // Backspace
        XCTAssertFalse(reaches(0x2c))  // ,
        XCTAssertFalse(reaches(0x2e))  // .
        XCTAssertFalse(reaches(0x30))  // 0
        XCTAssertFalse(reaches(0xff54))  // Down
    }

    func testANumberPastTheLastSuggestionIsTyped() {
        XCTAssertFalse(reaches(0x34, count: 3))
        XCTAssertTrue(reaches(0x33, count: 3))
    }

    func testModifiedKeysDismissThem() {
        XCTAssertFalse(reaches(0x41, mask: RimeModifier.shift))
        XCTAssertFalse(reaches(0x61, mask: RimeModifier.control))
        XCTAssertFalse(reaches(0x31, mask: RimeModifier.super))
    }
}
