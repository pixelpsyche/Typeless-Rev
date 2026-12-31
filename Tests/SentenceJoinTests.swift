import Testing
import CadenceCore

@Suite struct SentenceJoinTests {
    @Test func testLowercasesAFunctionWordMidSentence() {
        #expect(SentenceJoin.fitted("And she agreed.", before: "The meeting went well, ", after: nil) == "and she agreed.")
        #expect(SentenceJoin.fitted("The draft is ready.", before: "I think", after: nil) == "the draft is ready.")
    }

    @Test func testLeavesNamesAndAcronymsAlone() {
        #expect(SentenceJoin.fitted("Joanna agreed.", before: "and then, ", after: nil) == "Joanna agreed.")
        #expect(SentenceJoin.fitted("I agreed.", before: "and then, ", after: nil) == "I agreed.")
        #expect(SentenceJoin.fitted("IT signed off.", before: "and then, ", after: nil) == "IT signed off.")
    }

    @Test func testKeepsTheCapitalAfterASentenceEnds() {
        #expect(SentenceJoin.fitted("And she agreed.", before: "It went well. ", after: nil) == "And she agreed.")
        #expect(SentenceJoin.fitted("And she agreed.", before: nil, after: nil) == "And she agreed.")
        #expect(SentenceJoin.fitted("And she agreed.", before: "会议很顺利", after: nil) == "And she agreed.")
    }

    @Test func testDropsTheClosingPeriodWhenTheSentenceGoesOn() {
        #expect(SentenceJoin.fitted("Very quick.", before: nil, after: "brown fox") == "Very quick")
        #expect(SentenceJoin.fitted("Very quick.", before: nil, after: "Brown") == "Very quick.")
        #expect(SentenceJoin.fitted("Wait...", before: nil, after: "and") == "Wait...")
        #expect(SentenceJoin.fitted("Really?", before: nil, after: "and") == "Really?")
    }
}
