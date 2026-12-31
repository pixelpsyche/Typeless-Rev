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
    }

    @Test func testAcceptStripsWrappersQuotesAndFences() {
        #expect(RefinePrompt.accept("<think>\nhmm\n</think>\n```text\nHello world.\n```", for: "hello world") == "Hello world.")
        #expect(RefinePrompt.accept("<transcript>\n\"Hello world.\"\n</transcript>", for: "hello world") == "Hello world.")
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
    }
}
