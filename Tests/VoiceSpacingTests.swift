import Testing
import CadenceCore

@Suite struct VoiceSpacingTests {
    @Test func testEnglishAfterASentenceGetsASpace() {
        #expect(VoiceSpacing.padded("It works.", before: ".", after: nil) == " It works.")
        #expect(VoiceSpacing.padded("pm", before: "3", after: nil) == " pm")
    }

    @Test func testNoSpaceAfterWhitespaceOrAtTheStart() {
        #expect(VoiceSpacing.padded("It", before: " ", after: nil) == "It")
        #expect(VoiceSpacing.padded("It", before: "\n", after: nil) == "It")
        #expect(VoiceSpacing.padded("It", before: nil, after: nil) == "It")
    }

    @Test func testChineseTextNeverGetsALeadingSpace() {
        #expect(VoiceSpacing.padded("你好", before: "a", after: nil) == "你好")
        #expect(VoiceSpacing.padded("你好", before: "中", after: nil) == "你好")
    }

    @Test func testEnglishAfterChineseGetsASpace() {
        #expect(VoiceSpacing.padded("OK", before: "得", after: nil) == " OK")
    }

    @Test func testNoSpaceAfterOpenersJoinersOrFullWidthPunctuation() {
        for opener: Character in ["(", "“", "\"", "/", "@", "#", "-", "（", "「"] {
            #expect(VoiceSpacing.padded("word", before: opener, after: nil) == "word", "after \(opener)")
        }
        #expect(VoiceSpacing.padded("OK", before: "。", after: nil) == "OK")
        #expect(VoiceSpacing.padded("OK", before: "，", after: nil) == "OK")
    }

    @Test func testSpaceBeforeAnEnglishWordThatFollows() {
        #expect(VoiceSpacing.padded("quick", before: " ", after: "f") == "quick ")
        #expect(VoiceSpacing.padded("Done.", before: nil, after: "N") == "Done. ")
        #expect(VoiceSpacing.padded("quick", before: " ", after: " ") == "quick")
        #expect(VoiceSpacing.padded("quick", before: " ", after: ".") == "quick")
        #expect(VoiceSpacing.padded("你好", before: nil, after: "a") == "你好")
    }

    @Test func testBothEnds() {
        #expect(VoiceSpacing.padded("brown", before: "k", after: "f") == " brown ")
    }

    @Test func testEmptyTextStaysEmpty() {
        #expect(VoiceSpacing.padded("", before: "a", after: "b") == "")
    }
}
