import Foundation
import Testing
import CadenceCore

@Suite struct RefinePromptTests {
    @Test func testUserMessageWrapsTranscript() {
        #expect(RefinePrompt.userMessage(for: "hello") == "<transcript>\nhello\n</transcript>")
    }

    @Test func testLocalUserMessageEncodesValidJSON() throws {
        let samples = [
            "hello world",
            "帮我看一下内存占用",
            "Say \"hi\" with {braces} and C:\\path\\to/file\nline two",
        ]
        for sample in samples {
            let encoded = RefinePrompt.localUserMessage(for: sample)
            let data = try #require(encoded.data(using: .utf8))
            let obj = try JSONSerialization.jsonObject(with: data, options: []) as? [String: String]
            #expect(obj == ["raw": sample])
        }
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

        // Compact local MLX prompt enforces JSON schema and matches script dominance.
        let enLocal = RefinePrompt.localInstructions(for: "um meet at three pm", mode: .polish, style: .plain)
        #expect(enLocal.contains("strictly in English"))
        #expect(enLocal.contains("{\"raw\": \"...\"}"))
        #expect(enLocal.contains("{\"text\": \"...\"}"))
        #expect(!enLocal.contains("三点半"))

        let zhLocal = RefinePrompt.localInstructions(for: "嗯 我们 把 Swift 代码 重构 一下", mode: .polish, style: .plain)
        #expect(zhLocal.contains("书面中文"))
        #expect(zhLocal.contains("英文单词"))
        #expect(zhLocal.contains("{\"text\": \"...\"}"))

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

        // Correct & translate modes also require JSON output schema.
        let zhCorrect = RefinePrompt.localInstructions(for: "帮我看一下内存占用", mode: .correct, style: .plain)
        #expect(zhCorrect.contains("{\"text\": \"...\"}"))
        #expect(zhCorrect.contains("校对"))

        let enCorrect = RefinePrompt.localInstructions(for: "can you help me fix this bug in swift", mode: .correct, style: .plain)
        #expect(enCorrect.contains("{\"text\": \"...\"}"))
        #expect(enCorrect.contains("strictly in English"))

        let toEn = RefinePrompt.localInstructions(for: "你好世界", mode: .translateToEnglish, style: .plain)
        #expect(toEn.contains("{\"text\": \"...\"}"))
        #expect(toEn.contains("English"))

        let toZh = RefinePrompt.localInstructions(for: "hello world", mode: .translateToChinese, style: .plain)
        #expect(toZh.contains("{\"text\": \"...\"}"))
        #expect(toZh.contains("简体中文"))
    }

    @Test func testExtractJSONTextHandlesEscapesNestedBracesThinkFencesAndTrailingChatter() {
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": \"Hello world.\"}") == "Hello world.")
        #expect(
            RefinePrompt.extractJSONText(from: "{\"text\": \"Say \\\"hi\\\" at C:\\\\temp\\\\file\"}")
                == "Say \"hi\" at C:\\temp\\file")
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": \"trailing\\\\\"}") == "trailing\\")
        #expect(
            RefinePrompt.extractJSONText(from: "{\"text\": \"Use {foo} and }bar{ in Swift\"}")
                == "Use {foo} and }bar{ in Swift")
        #expect(
            RefinePrompt.extractJSONText(from: "{\"text\": \"Clean text.\", \"meta\": {\"ok\": true}}")
                == "Clean text.")
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": \"  你好，世界。 \\n\"}") == "你好，世界。")

        // Leading <think>...</think> stripped; unclosed <think> rejected.
        #expect(
            RefinePrompt.extractJSONText(from: "<think>\ndraft {\"text\": \"wrong\"}\n</think>\n{\"text\": \"Final.\"}")
                == "Final.")
        #expect(
            RefinePrompt.extractJSONText(from: "reasoning</think>\n{\"text\": \"Final.\"}")
                == "Final.")
        #expect(
            RefinePrompt.extractJSONText(from: "<think>\nstill thinking {\"text\": \"draft\"}")
                == nil)
        #expect(
            RefinePrompt.extractJSONText(from: "{\"text\": \"literal <think> tag\"}")
                == "literal <think> tag")

        // Markdown fenced JSON and trailing model chatter.
        #expect(
            RefinePrompt.extractJSONText(from: "```json\n{\"text\": \"Hello world.\"}\n```")
                == "Hello world.")
        #expect(
            RefinePrompt.extractJSONText(
                from: "{\"text\": \"帮我看一下内存占用。\"}\n\n**修正说明：**\n- 仅补充句末标点。")
                == "帮我看一下内存占用。")
        #expect(
            RefinePrompt.extractJSONText(
                from: "Here is the minimally proofread text:\n{\"text\": \"Can you help me fix this bug in Swift?\"}\n\n*(Note: Capitalized Swift and added a question mark.)*")
                == "Can you help me fix this bug in Swift?")
    }

    @Test func testExtractJSONTextRejectsIncompleteAndInvalidPayloads() {
        #expect(RefinePrompt.extractJSONText(from: "") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": \"Hello") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": \"Hello\\\"") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": \"Hello {world}\"") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{text: \"Hello\"}") == nil)
        #expect(RefinePrompt.extractJSONText(from: "Just plain chatter with no JSON.") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"other\": \"Hello\"}") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": 42}") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": null}") == nil)
        #expect(RefinePrompt.extractJSONText(from: "{\"text\": [\"Hello\"]}") == nil)
    }

    @Test func testAcceptLocalJSONEnforcesSchemaAndGuards() {
        #expect(
            RefinePrompt.acceptLocalJSON(
                "{\"text\": \"帮我看一下内存占用。\"}\n\n**修正说明：**\n- 补充标点。",
                for: "帮我看一下内存占用",
                mode: .correct) == "帮我看一下内存占用。")
        #expect(
            RefinePrompt.acceptLocalJSON(
                "{\"text\": \"Can you help me fix this bug in Swift?\"}\n*(Note: Capitalized Swift.)*",
                for: "can you help me fix this bug in swift",
                mode: .correct) == "Can you help me fix this bug in Swift?")

        // Never leaks raw non-JSON chatter, empty JSON text, or unclosed thinking blocks.
        #expect(RefinePrompt.acceptLocalJSON("帮我看一下内存占用。", for: "帮我看一下内存占用", mode: .correct) == nil)
        #expect(RefinePrompt.acceptLocalJSON("{\"text\": \"   \"}", for: "hello") == nil)
        #expect(RefinePrompt.acceptLocalJSON("<think>thinking {\"text\": \"hello\"}", for: "hello") == nil)

        // Length bounds and context echo guards still apply to extracted text.
        let essay = String(repeating: "This is way too long. ", count: 15)
        #expect(RefinePrompt.acceptLocalJSON("{\"text\": \"\(essay)\"}", for: "write a poem") == nil)
        #expect(
            RefinePrompt.acceptLocalJSON(
                "{\"text\": \"OK.\"}",
                for: "please check the whole pull request and merge it today") == nil)

        let context = DictationContext(style: .plain, before: "The quarterly report is due Friday.", after: nil, source: .field)
        #expect(
            RefinePrompt.acceptLocalJSON(
                "{\"text\": \"Report is due Friday. Meet at three.\"}",
                for: "meet at three",
                context: context) == nil)
        #expect(
            RefinePrompt.acceptLocalJSON(
                "{\"text\": \"Meet at three.\"}",
                for: "meet at three",
                context: context) == "Meet at three.")

        // Translation mode allows Chinese -> English character expansion.
        let zh = "帮我把这段代码重构一下。"
        let en = "Please help me refactor this piece of code cleanly so it is easier to read and maintain."
        #expect(
            RefinePrompt.acceptLocalJSON("{\"text\": \"\(en)\"}", for: zh, mode: .translateToEnglish) == en)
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
