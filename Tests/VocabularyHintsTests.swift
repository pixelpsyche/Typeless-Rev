import Testing
import CadenceCore

@Suite struct VocabularyHintsTests {
    @Test func testKeepsIdentifiersWhole() {
        let words = VocabularyHints.keywords(in: "open VoiceSession.swift and call setUp on speech_locale-2")
        #expect(words.contains("VoiceSession.swift"))
        #expect(words.contains("setUp"))
        #expect(words.contains("speech_locale-2"))
    }

    @Test func testDropsStopwordsAndShortWords() {
        #expect(VocabularyHints.keywords(in: "I think that we should run it") == [])
    }

    @Test func testKeepsAcronymsAndCapitalizedNames() {
        let words = VocabularyHints.keywords(in: "ask Bob about the LLM and the UI")
        #expect(Set(words) == ["Bob", "LLM", "UI"])
    }

    @Test func testMostRecentFirstWithoutDuplicates() {
        #expect(VocabularyHints.keywords(in: "pipeline polish Pipeline model") == ["model", "Pipeline", "polish"])
    }

    @Test func testTrailingPunctuationIsNotPartOfAWord() {
        #expect(VocabularyHints.keywords(in: "check the pipeline.") == ["pipeline", "check"])
    }

    @Test func testCapsWordsFromTheField() {
        let text = (1...100).map { "word\($0)" }.joined(separator: " ")
        let words = VocabularyHints.keywords(in: text)
        #expect(words.count == VocabularyHints.fieldLimit)
        #expect(words.first == "word100")
    }

    @Test func testNoFieldGivesTheFixedVocabulary() {
        #expect(VocabularyHints.terms(before: nil, style: .plain) == VocabularyHints.general)
        #expect(VocabularyHints.terms(before: "我们周三开会", style: .plain) == VocabularyHints.general)
    }

    @Test func testCodeStyleAddsCodeTerms() {
        let terms = VocabularyHints.terms(before: nil, style: .code)
        #expect(terms.contains("commit"))
        #expect(!(VocabularyHints.terms(before: nil, style: .chat).contains("commit")))
    }

    @Test func testCustomTermsAreParsedAndMergedAfterFieldWords() {
        let raw = """
            # Personal terms
            
              CadenceApp  
            Kubernetes
            # comment
            codex
            """
        let parsed = VocabularyHints.parseCustom(raw)
        #expect(parsed == ["CadenceApp", "Kubernetes", "codex"])
        let terms = VocabularyHints.terms(before: "use the custom_field", style: .plain, custom: parsed)
        #expect(terms.prefix(4) == ["custom_field", "CadenceApp", "Kubernetes", "codex"])
        #expect(terms.filter { $0.lowercased() == "codex" } == ["codex"])
    }

    @Test func testFieldWordsComeFirstAndDuplicatesIgnoreCase() {
        let terms = VocabularyHints.terms(before: "the PIPELINE is slow", style: .plain)
        #expect(terms.first == "slow")
        #expect(terms.filter { $0.lowercased() == "pipeline" } == ["PIPELINE"])
    }

    @Test func testTotalIsCapped() {
        let text = (1...100).map { "word\($0)" }.joined(separator: " ")
        #expect(VocabularyHints.terms(before: text, style: .code).count <= VocabularyHints.limit)
    }
}
