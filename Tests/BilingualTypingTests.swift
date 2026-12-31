import AppKit
import Testing
import CadenceCore

@Suite struct BilingualTypingTests {
    @Test func testInlineEnglishRunContinuesAcrossLowercaseAndDigitsAndStopsAtSpace() {
        var run = InlineEnglishRun()
        run.begin()  // e.g. Shift+G typed "G"
        #expect(run.isActive)

        let inputs: [(UInt16, String, NSEvent.ModifierFlags)] = [
            (34, "i", []), (17, "t", []), (4, "H", .shift), (32, "u", []),
            (11, "b", []), (47, ".", []), (0, "2", []),
        ]
        for (code, ch, flags) in inputs {
            let stayed = run.handleKeyDown(keyCode: code, characters: ch, flags: flags)
            #expect(stayed)
        }
        #expect(run.length == 8)

        // Space ends the run and returns false so normal handling resumes.
        let spaceStayed = run.handleKeyDown(keyCode: 49, characters: " ", flags: [])
        #expect(!spaceStayed)
        #expect(!run.isActive)
    }

    @Test func testInlineEnglishBackspaceDeletesBackThenExits() {
        var run = InlineEnglishRun()
        run.begin()  // "A"
        let pStayed = run.handleKeyDown(keyCode: 35, characters: "p", flags: [])
        #expect(pStayed)
        #expect(run.length == 2)

        let bs1 = run.handleKeyDown(keyCode: 51, characters: "\u{7f}", flags: [])
        #expect(bs1)
        #expect(run.isActive)
        #expect(run.length == 1)

        // Deleting the last letter passes Backspace to the host app and exits the run.
        let bs2 = run.handleKeyDown(keyCode: 51, characters: "\u{7f}", flags: [])
        #expect(bs2)
        #expect(!run.isActive)
        let nStayed = run.handleKeyDown(keyCode: 45, characters: "n", flags: [])
        #expect(!nStayed)
    }

    @Test func testBilingualPunctuationMapsChineseAndKeepsDigitNumbersASCII() {
        var punct = BilingualPunctuation()
        let cases: [(Character, Character?, String?)] = [
            (",", "好", "，"),
            (".", "好", "。"),
            ("?", "吗", "？"),
            ("!", "好", "！"),
            ("\"", nil, "“"),
            ("\"", "好", "”"),
            ("'", nil, "‘"),
            ("'", "a", "’"),
            (".", "3", "."),
            (":", "0", ":"),
        ]
        for (ch, prev, expected) in cases {
            let mapped = punct.map(ch, previousCharacter: prev)
            #expect(mapped == expected)
        }
    }

    @Test func testAutoSpaceInsertsSpaceAtHanLatinBoundary() {
        #expect(AutoSpace.padded("Claude", previous: "用") == " Claude")
        #expect(AutoSpace.padded("你好", previous: "k") == " 你好")
        #expect(AutoSpace.padded("好", previous: "你") == "好")
        #expect(AutoSpace.padded("world", previous: " ") == "world")
        #expect(AutoSpace.padded("GitHub", previous: "，") == "GitHub")
    }
}
