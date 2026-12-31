import Testing
import CadenceCore

@Suite struct DictationContextTests {
    @Test func testTrimsToTheTextNearestTheCursor() {
        let context = DictationContext(
            style: .plain, before: String(repeating: "a", count: 250) + "B", after: "C" + String(repeating: "d", count: 50),
            source: .field)
        #expect(context.before?.count == DictationContext.beforeLimit)
        #expect(context.before?.last == "B")
        #expect(context.after?.count == DictationContext.afterLimit)
        #expect(context.after?.first == "C")
    }

    @Test func testEmptyIsNil() {
        let context = DictationContext(style: .plain, before: "", after: "", source: .field)
        #expect(context.before == nil)
        #expect(context.after == nil)
    }

    @Test func testDropsAHalfSurrogateAtTheEdge() {
        let context = DictationContext(style: .plain, before: "\u{FFFD}hi", after: "yo\u{FFFD}", source: .field)
        #expect(context.before == "hi")
        #expect(context.after == "yo")
    }

    @Test func testAppStyles() {
        #expect(AppStyle.forApp("com.tinyspeck.slackmacgap") == .chat)
        #expect(AppStyle.forApp("com.apple.mail") == .document)
        #expect(AppStyle.forApp("com.apple.Terminal") == .code)
        #expect(AppStyle.forApp("com.jetbrains.intellij") == .code)
        #expect(AppStyle.forApp("com.apple.Safari") == .plain)
        #expect(AppStyle.forApp(nil) == .plain)
        #expect(AppStyle.plain.hint == nil)
    }
}
