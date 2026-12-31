import Foundation
import Testing
import CadenceCore

@Suite struct ModeMemoryTests {
    @Test func testPerAppRemembersLastSwitchPerBundleID() {
        var memory = ModeMemory()
        var bounce = FocusBounce()

        let m1 = memory.initialMode(
            for: "com.tencent.xinWeChat", policy: .perApp, currentControllerMode: .english, focusBounce: &bounce, at: 10)
        #expect(m1 == .english)
        memory.record(mode: .chinese, for: "com.tencent.xinWeChat")

        let m2 = memory.initialMode(
            for: "com.apple.Terminal", policy: .perApp, currentControllerMode: .english, focusBounce: &bounce, at: 20)
        #expect(m2 == .english)

        let m3 = memory.initialMode(
            for: "com.tencent.xinWeChat", policy: .perApp, currentControllerMode: .english, focusBounce: &bounce, at: 30)
        #expect(m3 == .chinese)
    }

    @Test func testAlwaysEnglishResetsUnlessBounce() {
        var memory = ModeMemory()
        memory.record(mode: .chinese, for: "com.apple.Notes")
        var bounce = FocusBounce()

        let m1 = memory.initialMode(
            for: "com.apple.Notes", policy: .alwaysEnglish, currentControllerMode: .chinese, focusBounce: &bounce, at: 10)
        #expect(m1 == .english)

        bounce.deactivated(at: 20)
        let m2 = memory.initialMode(
            for: "com.apple.Notes", policy: .alwaysEnglish, currentControllerMode: .chinese, focusBounce: &bounce, at: 21)
        #expect(m2 == .chinese)
    }

    @Test func testGlobalFollowsLastExplicitSwitchAcrossApps() {
        var memory = ModeMemory()
        var bounce = FocusBounce()

        memory.record(mode: .chinese, for: "com.apple.Notes")
        let mode = memory.initialMode(
            for: "com.microsoft.VSCode", policy: .global, currentControllerMode: .english, focusBounce: &bounce, at: 10)
        #expect(mode == .chinese)
    }
}
