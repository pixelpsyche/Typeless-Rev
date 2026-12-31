import Testing
import CadenceCore

@Suite struct WhisperTextTests {
    @Test func testPromptPutsHintsBeforeTheFieldText() {
        #expect(WhisperText.prompt(before: "  check the pipeline ", hints: ["pipeline", "polish"]) == "pipeline, polish. check the pipeline")
    }

    @Test func testPromptKeepsTheTailOfALongField() {
        let before = String(repeating: "a", count: 500) + "END"
        let prompt = WhisperText.prompt(before: before, hints: [])
        #expect(prompt?.count == 300)
        #expect(prompt?.hasSuffix("END") ?? false)
    }

    @Test func testNoPromptWithoutContext() {
        #expect(WhisperText.prompt(before: nil, hints: []) == nil)
        #expect(WhisperText.prompt(before: "   ", hints: []) == nil)
    }

    @Test func testLanguageCodes() {
        #expect(WhisperText.language(for: "auto") == nil)
        #expect(WhisperText.language(for: "zh-CN") == "zh")
        #expect(WhisperText.language(for: "en-US") == "en")
        #expect(WhisperText.language(for: "ja-JP") == "ja")
    }

    @Test func testCleanRemovesSpecialTokensAndSpaces() {
        #expect(WhisperText.clean("<|en|><|transcribe|>  Hello   world. <|endoftext|>") == "Hello world.")
    }

    @Test func testCleanDropsEmptyAndInventedLines() {
        #expect(WhisperText.clean("  <|endoftext|> ") == nil)
        #expect(WhisperText.clean("...") == nil)
        #expect(WhisperText.clean("Thank you for watching!") == nil)
        #expect(WhisperText.clean("字幕由Amara.org社区提供") == nil)
    }

    @Test func testCleanKeepsRealSpeechThatMentionsAPhrase() {
        let text = "Thanks for watching the build, now let's check the current pipeline and fix the tests."
        #expect(WhisperText.clean(text) == text)
    }

    @Test func testCleanDropsALoneInventedWord() {
        #expect(WhisperText.clean("you") == nil)
        #expect(WhisperText.clean(" You. ") == nil)
        #expect(WhisperText.clean("you can push now") == "you can push now")
    }

    @Test func testChinesePunctuationBecomesFullWidth() {
        #expect(WhisperText.clean("你好,这是一个测试.") == "你好，这是一个测试。")
        #expect(WhisperText.clean("我要去Costco买milk, 然后回家.") == "我要去Costco买milk, 然后回家。")
        #expect(WhisperText.clean("Hello, world.") == "Hello, world.")
    }

    @Test func testSilenceDetection() {
        #expect(WhisperText.isSilent([Float](repeating: 0, count: 32_000)))
        #expect(WhisperText.isSilent([Float](repeating: 0.002, count: 32_000)))
        var speech = [Float](repeating: 0, count: 32_000)
        for index in 8_000..<9_600 { speech[index] = index % 2 == 0 ? 0.2 : -0.2 }
        #expect(!(WhisperText.isSilent(speech)))
        #expect(WhisperText.isSilent([]))
    }
}
