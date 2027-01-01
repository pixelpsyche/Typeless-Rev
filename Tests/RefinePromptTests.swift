import Testing
import CadenceCore

@Suite struct RefinePromptTests {
    @Test func testUserMessageWrapsTranscript() {
        #expect(RefinePrompt.userMessage(for: "hello") == "<transcript>\nhello\n</transcript>")
    }

    @Test func testAllModesHaveDistinctSystemPrompts() {
        let prompts = Set(RefineMode.allCases.map(RefinePrompt.systemPrompt))
        #expect(prompts.count == RefineMode.allCases.count)
    }

    @Test func testInstructionsIncludeAppStyleAndContext() {
        let context = DictationContext(style: .code, before: "func run()", after: "return true", source: .field)
        let instructions = RefinePrompt.instructions(mode: .polish, style: .code, context: context)
        #expect(instructions.contains(AppStyle.code.hint!))
        #expect(instructions.contains("«func run()»"))
        #expect(instructions.contains("«return true»"))

        // Compact local MLX prompt matches script so <2B models never bleed Chinese examples into English.
        let enLocal = RefinePrompt.localInstructions(for: "um meet at three pm", mode: .polish, style: .plain)
        #expect(enLocal.contains("strictly in English"))
        #expect(!enLocal.contains("三点半"))

        let zhLocal = RefinePrompt.localInstructions(for: "嗯 我们 把 Swift 代码 重构 一下", mode: .polish, style: .plain)
        #expect(zhLocal.contains("书面中文"))
        #expect(zhLocal.contains("英文单词"))

        // An isolated stray Han character inside an English sentence must NOT flip local refinement to Chinese.
        let strayHanEnglish = RefinePrompt.localInstructions(
            for: "哎 I want to open settings and check for updates", mode: .polish, style: .plain)
        #expect(strayHanEnglish.contains("strictly in English"))
        #expect(!strayHanEnglish.contains("书面中文"))

        // Pure 1-char Chinese or Chinese-with-English-terms still uses Chinese instructions.
        let singleHan = RefinePrompt.localInstructions(for: "好", mode: .polish, style: .plain)
        #expect(singleHan.contains("书面中文"))
        let codeSwitchZh = RefinePrompt.localInstructions(for: "帮我看下 GitHub Actions", mode: .polish, style: .plain)
        #expect(codeSwitchZh.contains("书面中文"))
    }

    @Test func testAcceptStripsWrappersQuotesAndFences() {
        #expect(RefinePrompt.accept("<think>\nhmm\n</think>\n```text\nHello world.\n```", for: "hello world") == "Hello world.")
        #expect(RefinePrompt.accept("<transcript>\n\"Hello world.\"\n</transcript>", for: "hello world") == "Hello world.")
        #expect(RefinePrompt.accept("<transcript>Hello world.", for: "hello world") == "Hello world.")
        #expect(RefinePrompt.accept("<think>\nstill thinking without closing", for: "hello world") == nil)
    }

    @Test func testAcceptKeepsIntentionalQuotesWhenInputWasQuoted() {
        #expect(RefinePrompt.accept("\"Hello world.\"", for: "\"hello world\"") == "\"Hello world.\"")
    }

    @Test func testRejectsEmptyRunawayAndCollapsedReplies() {
        #expect(RefinePrompt.accept("   ", for: "hello") == nil)
        let essay = String(repeating: "This is way too long. ", count: 15)
        #expect(RefinePrompt.accept(essay, for: "write a poem") == nil)
        #expect(RefinePrompt.accept("OK.", for: "please check the whole pull request and merge it today") == nil)
    }

    @Test func testTranslationAllowsChineseToEnglishLengthExpansion() {
        let zh = "帮我把这段代码重构一下。"
        let en = "Please help me refactor this piece of code cleanly so it is easier to read and maintain."
        #expect(RefinePrompt.accept(en, for: zh, mode: .translateToEnglish) == en)
    }

    @Test func testRejectsContextEcho() {
        let context = DictationContext(style: .plain, before: "The quarterly report is due Friday.", after: nil, source: .field)
        #expect(RefinePrompt.accept("Report is due Friday. Meet at three.", for: "meet at three", context: context) == nil)
        #expect(RefinePrompt.accept("Meet at three.", for: "meet at three", context: context) == "Meet at three.")
    }

    @Test func testTimeoutBudgets() {
        #expect(RefinePrompt.timeout(for: "") == .milliseconds(30_000))
        #expect(RefinePrompt.timeout(for: String(repeating: "a", count: 100)) == .milliseconds(32_500))
        #expect(RefinePrompt.timeout(for: String(repeating: "字", count: 2_000)) == .milliseconds(50_000))
        #expect(RefinePrompt.localTimeout(for: "") == .milliseconds(4_000))
        #expect(RefinePrompt.localTimeout(for: String(repeating: "a", count: 100), scale: 1.5) == .milliseconds(9_750))
        #expect(RefinePrompt.maxTokens(for: "hi") == 48)
        #expect(RefinePrompt.maxTokens(for: String(repeating: "字", count: 500)) == 512)
        #expect(RefinePrompt.maxTokens(for: String(repeating: "字", count: 50), mode: .translateToEnglish) == 232)
    }
}
