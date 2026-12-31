import Testing
import CadenceCore

@Suite struct SuggestionKeysTests {
    private func reaches(_ keycode: Int32, mask: Int32 = 0, count: Int = 5) -> Bool {
        SuggestionKeys.reachSuggestions(RimeKeyEvent(keycode: keycode, mask: mask), count: count)
    }

    @Test func testLettersNumbersAndEscapeReachThem() {
        #expect(reaches(0x61))  // a
        #expect(reaches(0x7a))  // z
        #expect(reaches(0x31))  // 1
        #expect(reaches(0x35))  // 5
        #expect(reaches(0xff1b))  // Escape
        #expect(reaches(0x61, mask: RimeModifier.lock))
    }

    @Test func testOtherKeysDismissThemFirst() {
        #expect(!(reaches(0x20)))  // Space
        #expect(!(reaches(0xff0d)))  // Return
        #expect(!(reaches(0xff08)))  // Backspace
        #expect(!(reaches(0x2c)))  // ,
        #expect(!(reaches(0x2e)))  // .
        #expect(!(reaches(0x30)))  // 0
        #expect(!(reaches(0xff54)))  // Down
    }

    @Test func testANumberPastTheLastSuggestionIsTyped() {
        #expect(!(reaches(0x34, count: 3)))
        #expect(reaches(0x33, count: 3))
    }

    @Test func testModifiedKeysDismissThem() {
        #expect(!(reaches(0x41, mask: RimeModifier.shift)))
        #expect(!(reaches(0x61, mask: RimeModifier.control)))
        #expect(!(reaches(0x31, mask: RimeModifier.super)))
    }
}
