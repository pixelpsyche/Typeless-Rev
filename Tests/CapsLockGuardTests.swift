import AppKit
import Testing
import CadenceCore

@Suite struct CapsLockGuardTests {
    @Test func testEveryPressSwitchesLanguage() {
        let caps = CapsLockGuard()
        #expect(caps.press(shift: false, at: 1) == .switchLanguage)
        #expect(caps.press(shift: false, at: 2) == .switchLanguage)
        #expect(caps.press(shift: false, at: 3) == .switchLanguage)
    }

    /// Seen on 2026-10-04: the same event arrived twice, 5 to 37 ms apart.
    @Test func testDuplicateEventIsOnePress() {
        let caps = CapsLockGuard()
        #expect(caps.press(shift: false, at: 1) == .switchLanguage)
        #expect(caps.press(shift: false, at: 1.037) == nil)
        #expect(caps.press(shift: false, at: 1.5) == .switchLanguage)
    }

    @Test func testShiftTurnsCapsLockOnAndOff() {
        let caps = CapsLockGuard()
        #expect(caps.press(shift: true, at: 1) == .capsLockOn)
        #expect(caps.isOn)
        #expect(caps.press(shift: true, at: 2) == .capsLockOff)
        #expect(!(caps.isOn))
    }

    @Test func testKeyAloneTurnsCapsLockOffBeforeSwitching() {
        let caps = CapsLockGuard()
        _ = caps.press(shift: true, at: 1)
        #expect(caps.press(shift: false, at: 2) == .capsLockOff)
        #expect(caps.press(shift: false, at: 3) == .switchLanguage)
    }

    @Test func testLettersPassThroughWhenNothingIsLocked() {
        #expect(CapsLockGuard().englishText("a", flags: []) == nil)
        #expect(CapsLockGuard().englishText("A", flags: .shift) == nil)
    }

    /// The real lock is left on by every other press; it must not give capitals.
    @Test func testRealLockAloneTypesLowerCase() {
        let caps = CapsLockGuard()
        #expect(caps.englishText("A", flags: .capsLock) == "a")
        #expect(caps.englishText("A", flags: [.capsLock, .shift]) == "A")
    }

    @Test func testCapsLockTypesCapitalsAndShiftFlipsThem() {
        let caps = CapsLockGuard()
        _ = caps.press(shift: true, at: 1)
        #expect(caps.englishText("a", flags: []) == "A")
        #expect(caps.englishText("a", flags: .capsLock) == "A")
        #expect(caps.englishText("A", flags: .shift) == "a")
    }

    @Test func testShortcutsAndNonLettersGoToTheApp() {
        let caps = CapsLockGuard()
        _ = caps.press(shift: true, at: 1)
        #expect(caps.englishText("c", flags: [.command]) == nil)
        #expect(caps.englishText("a", flags: [.option]) == nil)
        #expect(caps.englishText("1", flags: []) == nil)
        #expect(caps.englishText("/", flags: [.capsLock]) == nil)
        #expect(caps.englishText(nil, flags: [.capsLock]) == nil)
    }
}
