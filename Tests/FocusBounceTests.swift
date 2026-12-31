import Foundation
import Testing
import CadenceCore

@Suite struct FocusBounceTests {
    @Test func testFirstActivationStartsInEnglish() {
        var focus = FocusBounce()
        let mode = focus.modeOnActivation(current: .chinese, at: 10)
        #expect(mode == .english)
    }

    /// Control Center took input for 21 ms and Chinese was kept.
    @Test func testBounceKeepsChinese() {
        var focus = FocusBounce()
        focus.deactivated(at: 36.550)
        let mode = focus.modeOnActivation(current: .chinese, at: 36.571)
        #expect(mode == .chinese)
    }

    @Test func testComingBackLaterStartsInEnglish() {
        var focus = FocusBounce()
        focus.deactivated(at: 10)
        let mode = focus.modeOnActivation(current: .chinese, at: 10 + FocusBounce.window)
        #expect(mode == .english)
    }

    @Test func testABounceIsUsedOnce() {
        var focus = FocusBounce()
        focus.deactivated(at: 10)
        let m1 = focus.modeOnActivation(current: .chinese, at: 10.1)
        #expect(m1 == .chinese)
        // Activated again without losing focus in between: a fresh start.
        let m2 = focus.modeOnActivation(current: .chinese, at: 10.2)
        #expect(m2 == .english)
    }

    @Test func testEnglishStaysEnglish() {
        var focus = FocusBounce()
        focus.deactivated(at: 10)
        let mode = focus.modeOnActivation(current: .english, at: 10.1)
        #expect(mode == .english)
    }
}
