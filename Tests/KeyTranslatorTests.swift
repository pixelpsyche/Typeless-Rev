import AppKit
import Testing
import CadenceCore

@Suite struct KeyTranslatorTests {
    private func key(_ code: UInt16, _ chars: String?, _ flags: NSEvent.ModifierFlags = []) -> RimeKeyEvent? {
        KeyTranslator.keyDown(keyCode: code, charactersIgnoringModifiers: chars, flags: flags)
    }

    @Test func testPlainLetter() {
        #expect(key(0, "a") == RimeKeyEvent(keycode: 0x61, mask: 0))
    }

    @Test func testShiftedLetterIsUppercaseWithShiftMask() {
        #expect(key(0, "A", .shift) == RimeKeyEvent(keycode: 0x41, mask: RimeModifier.shift))
    }

    @Test func testCapsLockUppercasesLetters() {
        #expect(key(0, "a", .capsLock) == RimeKeyEvent(keycode: 0x41, mask: RimeModifier.lock))
    }

    @Test func testShiftWithCapsLockCancelsOut() {
        #expect(key(0, "A", [.shift, .capsLock]) == RimeKeyEvent(keycode: 0x61, mask: RimeModifier.shift | RimeModifier.lock))
    }

    @Test func testShiftedPunctuationKeepsSymbol() {
        #expect(key(18, "!", .shift) == RimeKeyEvent(keycode: 0x21, mask: RimeModifier.shift))
    }

    /// Under the ABC override AppKit reports Shift+/ as "/" ignoring modifiers and "?" with them.
    @Test func testShiftedPunctuationUsesTypedCharacter() {
        let shifted: [(code: UInt16, base: String, typed: String)] = [
            (44, "/", "?"), (41, ";", ":"), (39, "'", "\""), (43, ",", "<"), (47, ".", ">"),
            (18, "1", "!"), (33, "[", "{"), (27, "-", "_"),
        ]
        for (code, base, typed) in shifted {
            #expect(KeyTranslator.keyDown(
                    keyCode: code, characters: typed, charactersIgnoringModifiers: base, flags: .shift) == RimeKeyEvent(keycode: Int32(typed.unicodeScalars.first!.value), mask: RimeModifier.shift), "\(typed)")
        }
    }

    @Test func testControlShiftKeepsBaseCharacter() {
        #expect(KeyTranslator.keyDown(
                keyCode: 44, characters: "\u{1f}", charactersIgnoringModifiers: "/", flags: [.control, .shift]) == RimeKeyEvent(keycode: 0x2f, mask: RimeModifier.control | RimeModifier.shift))
    }

    @Test func testShiftedLetterFromCharactersStillFoldsCase() {
        #expect(KeyTranslator.keyDown(keyCode: 0, characters: "a", charactersIgnoringModifiers: "a", flags: [.shift, .capsLock]) == RimeKeyEvent(keycode: 0x61, mask: RimeModifier.shift | RimeModifier.lock))
    }

    @Test func testControlCombinationUsesBaseLetter() {
        #expect(key(45, "n", .control) == RimeKeyEvent(keycode: 0x6e, mask: RimeModifier.control))
    }

    @Test func testOptionAndCommandMasks() {
        #expect(key(0, "a", [.option, .command])?.mask == RimeModifier.alt | RimeModifier.super)
    }

    @Test func testEditingKeys() {
        #expect(key(36, "\r")?.keycode == 0xff0d)
        #expect(key(51, "\u{7f}")?.keycode == 0xff08)
        #expect(key(53, "\u{1b}")?.keycode == 0xff1b)
        #expect(key(48, "\t")?.keycode == 0xff09)
        #expect(key(49, " ")?.keycode == 0x20)
        #expect(key(117, "\u{F728}")?.keycode == 0xffff)
    }

    @Test func testArrowsAndPaging() {
        #expect(key(123, "\u{F702}")?.keycode == 0xff51)
        #expect(key(126, "\u{F700}")?.keycode == 0xff52)
        #expect(key(124, "\u{F703}")?.keycode == 0xff53)
        #expect(key(125, "\u{F701}")?.keycode == 0xff54)
        #expect(key(116, "\u{F72C}")?.keycode == 0xff55)
        #expect(key(121, "\u{F72D}")?.keycode == 0xff56)
    }

    @Test func testFunctionAndKeypadKeys() {
        #expect(key(122, "\u{F704}")?.keycode == 0xffbe)  // F1
        #expect(key(111, "\u{F70F}")?.keycode == 0xffc9)  // F12
        #expect(key(82, "0")?.keycode == 0xffb0)
        #expect(key(83, "1")?.keycode == 0xffb1)
        #expect(key(92, "9")?.keycode == 0xffb9)
    }

    @Test func testNonLatinCharactersUseUnicodeKeysyms() {
        #expect(key(0, "é")?.keycode == 0xe9)
        #expect(key(0, "中")?.keycode == 0x0100_4e2d)
    }

    @Test func testUnmappedKeysAreIgnored() {
        #expect(key(200, "\u{F700}") == nil)  // unknown private-use function key
        #expect(key(200, "\u{01}") == nil)  // control character
        #expect(key(200, "") == nil)
        #expect(key(200, nil) == nil)
    }
}
