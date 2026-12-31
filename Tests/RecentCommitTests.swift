import Testing
import CadenceCore

@Suite struct RecentCommitTests {
    private func context(_ before: String?, _ after: String? = nil) -> DictationContext {
        DictationContext(style: .plain, before: before, after: after, source: .field)
    }

    @Test func testEmptyRecordHasNoContext() {
        #expect(RecentCommit().context(style: .plain, currentCaret: 0) == nil)
    }

    @Test func testRunsContinueFromWhatPrecededTheCursor() {
        var recent = RecentCommit()
        recent.record("Hello.", context: context("Intro: "), caretAfter: 13)
        recent.record(" World.", context: recent.context(style: .plain, currentCaret: 13), caretAfter: 20)
        let next = recent.context(style: .chat, currentCaret: 20)
        #expect(next?.before == "Intro: Hello. World.")
        #expect(next?.source == .ledger)
        #expect(next?.style == .chat)
    }

    @Test func testKeepsWhatFollowedTheCursor() {
        var recent = RecentCommit()
        recent.record("a", context: context(nil, "tail"), caretAfter: 1)
        #expect(recent.context(style: .plain, currentCaret: 1)?.after == "tail")
    }

    @Test func testOnlyTheEndIsKept() {
        var recent = RecentCommit()
        recent.record(String(repeating: "x", count: 300) + "end", context: nil, caretAfter: nil)
        let before = recent.context(style: .plain, currentCaret: nil)?.before
        #expect(before?.count == DictationContext.beforeLimit)
        #expect(before?.hasSuffix("end") == true)
    }

    @Test func testAMovedCursorDropsTheRecord() {
        var recent = RecentCommit()
        recent.record("Hello.", context: nil, caretAfter: 6)
        #expect(recent.context(style: .plain, currentCaret: 2) == nil)
    }

    @Test func testAnUnknownCursorIsTakenAsUnmoved() {
        var recent = RecentCommit()
        recent.record("Hello.", context: nil, caretAfter: nil)
        #expect(recent.context(style: .plain, currentCaret: 2)?.before == "Hello.")
        recent.record("Hello.", context: nil, caretAfter: 6)
        #expect(recent.context(style: .plain, currentCaret: nil)?.before == "Hello.")
    }

    @Test func testInvalidateClearsIt() {
        var recent = RecentCommit()
        recent.record("Hello.", context: nil, caretAfter: 6)
        recent.invalidate()
        #expect(recent.context(style: .plain, currentCaret: 6) == nil)
    }
}
