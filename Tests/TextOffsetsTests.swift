import Testing
import CadenceCore

@Suite struct TextOffsetsTests {
    @Test func testASCIIOffsetsAreIdentity() {
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 0, in: "ni hao") == 0)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 3, in: "ni hao") == 3)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 6, in: "ni hao") == 6)
    }

    @Test func testCJKIsThreeBytesButOneUTF16Unit() {
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 3, in: "你好") == 1)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 6, in: "你好") == 2)
    }

    @Test func testAstralCharactersAreTwoUTF16Units() {
        let s = "a😀b"  // bytes: a(1) 😀(4) b(1)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 1, in: s) == 1)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 5, in: s) == 3)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 6, in: s) == 4)
    }

    @Test func testOffsetInsideACharacterRoundsDown() {
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 2, in: "你好") == 0)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 4, in: "你好") == 1)
    }

    @Test func testOutOfRangeOffsetsAreClamped() {
        #expect(TextOffsets.utf16Offset(forUTF8Offset: -5, in: "abc") == 0)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 99, in: "abc") == 3)
        #expect(TextOffsets.utf16Offset(forUTF8Offset: 0, in: "") == 0)
    }
}
