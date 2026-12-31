import Testing
import CadenceCore

@Suite struct TranscriptAccumulatorTests {
    @Test func testVolatileResultsReplaceEachOther() {
        var transcript = TranscriptAccumulator()
        transcript.apply("hel", isFinal: false)
        transcript.apply("hello wor", isFinal: false)
        #expect(transcript.text == "hello wor")
    }

    @Test func testFinalResultIsKeptAndClearsTheVolatileGuess() {
        var transcript = TranscriptAccumulator()
        transcript.apply("hello wor", isFinal: false)
        transcript.apply("hello world. ", isFinal: true)
        #expect(transcript.text == "hello world. ")
        #expect(transcript.volatile == "")
    }

    @Test func testFinalAndVolatileAreConcatenated() {
        var transcript = TranscriptAccumulator()
        transcript.apply("你好。", isFinal: true)
        transcript.apply("今天", isFinal: false)
        #expect(transcript.text == "你好。今天")
        transcript.apply("今天天气", isFinal: false)
        transcript.apply("今天天气很好。", isFinal: true)
        #expect(transcript.text == "你好。今天天气很好。")
    }

    @Test func testEmptyByDefault() {
        #expect(TranscriptAccumulator().text == "")
    }
}
