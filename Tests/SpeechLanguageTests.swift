import Testing
import CadenceCore

@Suite struct SpeechLanguageTests {
    private func track(_ text: String, confidence: Double? = nil) -> RecognitionTrack {
        var track = RecognitionTrack()
        if let confidence {
            track.apply(text, isFinal: true, confidence: (sum: confidence * Double(text.count), weight: text.count))
        } else {
            track.apply(text, isFinal: false)
        }
        return track
    }

    // MARK: - Track

    @Test func testConfidenceIsLengthWeightedAndOnlyFromFinals() {
        var t = RecognitionTrack()
        #expect(t.confidence == nil)
        t.apply("guess", isFinal: false, confidence: (sum: 5, weight: 5))
        #expect(t.confidence == nil)
        t.apply("ab", isFinal: true, confidence: (sum: 2 * 1.0, weight: 2))
        t.apply("cdef", isFinal: true, confidence: (sum: 4 * 0.5, weight: 4))
        #expect(abs((t.confidence!) - ((2.0 + 2.0) / 6.0)) <= 1e-9)
        #expect(t.text == "abcdef")
    }

    @Test func testFinalWithoutConfidenceLeavesItUnknown() {
        var t = RecognitionTrack()
        t.apply("hello", isFinal: true)
        #expect(t.confidence == nil)
    }

    // MARK: - Script

    @Test func testHanShare() {
        #expect(LanguagePicker.hanShare("hello world") == 0)
        #expect(LanguagePicker.hanShare("你好") == 1)
        #expect(abs((LanguagePicker.hanShare("你好 ab")) - (0.5)) <= 1e-9)
        #expect(LanguagePicker.hanShare("，。 123") == 0)
        #expect(LanguagePicker.hanShare("") == 0)
    }

    // MARK: - Live preview

    @Test func testLiveLeaderFollowsTheScript() {
        #expect(LanguagePicker.liveLeader(english: track("Ni hao"), chinese: track("你好")) == .chinese)
        #expect(LanguagePicker.liveLeader(english: track("Hello"), chinese: track("Hellowo")) == .english)
        #expect(LanguagePicker.liveLeader(english: track(""), chinese: track("")) == .chinese)
        #expect(LanguagePicker.liveLeader(english: track("Hello"), chinese: track("")) == .english)
        // Stray hallucinated Chinese characters inside mostly-Latin Mandarin output must not hijack English preview.
        #expect(
            LanguagePicker.liveLeader(
                english: track("I want to open settings and check for updates"),
                chinese: track("哎，want to open set in and check for of date")) == .english)
        #expect(
            LanguagePicker.liveLeader(
                english: track("Continue please"),
                chinese: track("恳切Ainley please")) == .english)
        // Genuine code-switched Chinese stays Chinese in live preview.
        #expect(
            LanguagePicker.liveLeader(
                english: track("Don't have PR"),
                chinese: track("打开 GitHub 看一下 PR")) == .chinese)
        // Once finalized confidence margin is clear, confidence wins immediately.
        #expect(
            LanguagePicker.liveLeader(
                english: track("Hello", confidence: 0.92),
                chinese: track("哈喽", confidence: 0.34)) == .english)
    }

    // MARK: - Final decision, with the numbers measured on synthesized speech

    @Test func testEnglishSpeechIsEnglishDespiteTheMandarinModelBeingMoreConfident() {
        let english = track("Hello, world. This is a speech test.", confidence: 0.81)
        let chinese = track("Helloworld this is a speach test.", confidence: 0.87)
        #expect(LanguagePicker.winner(english: english, chinese: chinese, hint: nil) == .english)
        #expect(LanguagePicker.winner(english: english, chinese: chinese, hint: .chinese) == .english)
    }

    @Test func testMandarinSpeechIsChineseWhateverTheHint() {
        let english = track("Ni hao, shi ji, shi, yi, yi.", confidence: 0.18)
        let chinese = track("你好，世界。这是一个语音测试。", confidence: 0.91)
        #expect(LanguagePicker.winner(english: english, chinese: chinese, hint: nil) == .chinese)
        #expect(LanguagePicker.winner(english: english, chinese: chinese, hint: .english) == .chinese)
    }

    @Test func testChineseWithEnglishWordsIsChinese() {
        // The English recognizer heard nothing it could use.
        let chinese = track("我今天要去 Costco 买一些 milk，然后回家写 swift 代码。", confidence: 0.92)
        #expect(LanguagePicker.winner(english: track(""), chinese: chinese, hint: .english) == .chinese)
    }

    @Test func testNothingHeardIsEmptyChinese() {
        #expect(LanguagePicker.winner(english: track(""), chinese: track(""), hint: .english) == .chinese)
    }

    @Test func testBothConvincedFallsBackToTheHintThenToTheHanShare() {
        let english = track("Please send it to Wang Wei tomorrow", confidence: 0.9)
        let mostlyEnglish = track("Please send it to 王伟 tomorrow", confidence: 0.9)
        #expect(LanguagePicker.winner(english: english, chinese: mostlyEnglish, hint: .chinese) == .chinese)
        #expect(LanguagePicker.winner(english: english, chinese: mostlyEnglish, hint: .english) == .english)
        #expect(LanguagePicker.winner(english: english, chinese: mostlyEnglish, hint: nil) == .english)
        let mostlyChinese = track("我明天会发给 Wang 你", confidence: 0.9)
        #expect(LanguagePicker.winner(english: english, chinese: mostlyChinese, hint: nil) == .chinese)
    }

    @Test func testAnEnglishTranscriptWithoutConfidenceDoesNotOutvoteHan() {
        let english = track("Ni hao")  // volatile only
        let chinese = track("你好", confidence: 0.9)
        #expect(LanguagePicker.winner(english: english, chinese: chinese, hint: .english) == .chinese)
    }

    @Test func testEnglishConfidenceMarginBeatsHallucinatedChineseRegardlessOfHint() {
        // Real empirical cases from DictationTranscriber where zh-CN hallucinated Chinese inside English.
        let helloEN = track("Hello", confidence: 0.92)
        let helloZH = track("哈喽", confidence: 0.34)
        #expect(LanguagePicker.winner(english: helloEN, chinese: helloZH, hint: .chinese) == .english)
        #expect(LanguagePicker.winner(english: helloEN, chinese: helloZH, hint: nil) == .english)

        let contEN = track("Continue please", confidence: 0.96)
        let contZH = track("恳切Ainley please", confidence: 0.45)
        #expect(LanguagePicker.winner(english: contEN, chinese: contZH, hint: .chinese) == .english)

        let openEN = track("I want to open settings and check for updates", confidence: 0.96)
        let openZH = track("哎，want to open set in and check for of date", confidence: 0.34)
        #expect(LanguagePicker.winner(english: openEN, chinese: openZH, hint: .chinese) == .english)

        let beijingEN = track("Please send this email to Beijing office tomorrow", confidence: 0.83)
        let beijingZH = track("所以散这些没有准备shang of face tomorrow", confidence: 0.28)
        #expect(LanguagePicker.winner(english: beijingEN, chinese: beijingZH, hint: .chinese) == .english)
        #expect(LanguagePicker.winner(english: beijingEN, chinese: beijingZH, hint: nil) == .english)

        // Moderate English confidence still beats very weak garbled Mandarin track.
        let accentedEN = track("Refactor this function cleanly", confidence: 0.52)
        let accentedZH = track("的 factor this function clean", confidence: 0.25)
        #expect(LanguagePicker.winner(english: accentedEN, chinese: accentedZH, hint: .chinese) == .english)
    }

    @Test func testMandarinConfidenceMarginBeatsEnglishEvenWithEnglishModeHint() {
        let zhCodeEN = track("Don't have PR", confidence: 0.12)
        let zhCodeZH = track("打开 GitHub 看一下 PR", confidence: 0.73)
        #expect(LanguagePicker.winner(english: zhCodeEN, chinese: zhCodeZH, hint: .english) == .chinese)

        let shortZH_EN = track("Niihau", confidence: 0.55)
        let shortZH_ZH = track("你好", confidence: 0.96)
        #expect(LanguagePicker.winner(english: shortZH_EN, chinese: shortZH_ZH, hint: .english) == .chinese)
    }
}
