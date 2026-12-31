import AppKit
import Testing
import CadenceCore

@Suite struct PushToTalkTests {
    @Test func testPressAndRelease() {
        var detector = PushToTalkDetector(key: .rightOption)
        let press = detector.flagsChanged(keyCode: 61, flags: .option)
        #expect(press == .press)
        #expect(detector.isDown)
        let release = detector.flagsChanged(keyCode: 61, flags: [])
        #expect(release == .release)
        #expect(!detector.isDown)
    }

    @Test func testOtherModifiersAreIgnored() {
        var detector = PushToTalkDetector(key: .rightOption)
        let leftOpt = detector.flagsChanged(keyCode: 58, flags: .option)
        let leftShift = detector.flagsChanged(keyCode: 56, flags: .shift)
        #expect(leftOpt == nil)
        #expect(leftShift == nil)
        #expect(!detector.isDown)
    }

    /// Option plus device bits: 0x40 is the right key, 0x20 the left one.
    private func option(_ deviceBits: UInt) -> NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.option.rawValue | deviceBits)
    }

    @Test func testReleaseWithLeftTwinStillHeld() {
        var detector = PushToTalkDetector(key: .rightOption)
        let p1 = detector.flagsChanged(keyCode: 61, flags: option(0x40))
        #expect(p1 == .press)
        // Left Option goes down while the right one is held: not ours.
        let p2 = detector.flagsChanged(keyCode: 58, flags: option(0x60))
        #expect(p2 == nil)
        // Releasing the right key leaves the Option flag set by the left key.
        let p3 = detector.flagsChanged(keyCode: 61, flags: option(0x20))
        #expect(p3 == .release)
        #expect(!detector.isDown)
    }

    @Test func testDuplicatePressIsNotARelease() {
        var detector = PushToTalkDetector(key: .rightOption)
        let p1 = detector.flagsChanged(keyCode: 61, flags: option(0x40))
        let p2 = detector.flagsChanged(keyCode: 61, flags: option(0x40))
        #expect(p1 == .press)
        #expect(p2 == nil)
        #expect(detector.isDown)
        let p3 = detector.flagsChanged(keyCode: 61, flags: [])
        #expect(p3 == .release)
    }

    @Test func testDuplicatePressWithoutDeviceBitsIsNotARelease() {
        var detector = PushToTalkDetector(key: .rightOption)
        let p1 = detector.flagsChanged(keyCode: 61, flags: .option)
        let p2 = detector.flagsChanged(keyCode: 61, flags: .option)
        let p3 = detector.flagsChanged(keyCode: 61, flags: [])
        #expect(p1 == .press)
        #expect(p2 == nil)
        #expect(p3 == .release)
    }

    @Test func testRightControlAndCommandUseTheirOwnBits() {
        var control = PushToTalkDetector(key: .rightControl)
        let rightControl = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.control.rawValue | 0x2000)
        let c1 = control.flagsChanged(keyCode: 62, flags: rightControl)
        let c2 = control.flagsChanged(keyCode: 62, flags: NSEvent.ModifierFlags(rawValue: 0x100))
        #expect(c1 == .press)
        #expect(c2 == .release)

        var command = PushToTalkDetector(key: .rightCommand)
        let rightCommand = NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.command.rawValue | 0x10)
        let m1 = command.flagsChanged(keyCode: 54, flags: rightCommand)
        let m2 = command.flagsChanged(keyCode: 54, flags: rightCommand)
        #expect(m1 == .press)
        #expect(m2 == nil)
    }

    @Test func testSpuriousReleaseWithoutPressIsIgnored() {
        var detector = PushToTalkDetector(key: .rightOption)
        let rel = detector.flagsChanged(keyCode: 61, flags: [])
        #expect(rel == nil)
        #expect(!detector.isDown)
    }

    @Test func testResetForgetsAHeldKey() {
        var detector = PushToTalkDetector(key: .rightControl)
        let p1 = detector.flagsChanged(keyCode: 62, flags: .control)
        #expect(p1 == .press)
        detector.reset()
        let p2 = detector.flagsChanged(keyCode: 62, flags: .control)
        #expect(p2 == .press)
    }

    @Test func testEveryKeyHasADistinctKeyCode() {
        #expect(Set(PushToTalkKey.allCases.map(\.keyCode)).count == PushToTalkKey.allCases.count)
    }

    @Test func testDictationKeyIsAKeyNotAModifier() {
        var detector = PushToTalkDetector(key: .dictationKey)
        let f1 = detector.flagsChanged(keyCode: 79, flags: [])
        let d1 = detector.keyDown(keyCode: 79)
        let d2 = detector.keyDown(keyCode: 79)
        let u1 = detector.keyUp(keyCode: 79)
        let u2 = detector.keyUp(keyCode: 79)
        #expect(f1 == nil)
        #expect(d1 == .press)
        #expect(d2 == nil)
        #expect(u1 == .release)
        #expect(u2 == nil)
    }

    @Test func testDictationKeyAcceptsPlainF5() {
        var detector = PushToTalkDetector(key: .dictationKey)
        let d1 = detector.keyDown(keyCode: 96)
        let u1 = detector.keyUp(keyCode: 96)
        let d2 = detector.keyDown(keyCode: 97)
        #expect(d1 == .press)
        #expect(u1 == .release)
        #expect(d2 == nil)
    }

    @Test func testModifierKeysIgnoreKeyDown() {
        var detector = PushToTalkDetector(key: .rightOption)
        let d1 = detector.keyDown(keyCode: 61)
        let d2 = detector.keyDown(keyCode: 79)
        #expect(d1 == nil)
        #expect(d2 == nil)
    }

    @Test func testTapToggles() {
        var tap = ModifierTap()
        tap.press(at: 10)
        let rel = tap.release(at: 10.2)
        #expect(rel)
    }

    @Test func testLongPressIsNotATap() {
        var tap = ModifierTap()
        tap.press(at: 10)
        let rel = tap.release(at: 11)
        #expect(!rel)
    }

    @Test func testShortcutIsNotATap() {
        var tap = ModifierTap()
        tap.press(at: 10)
        tap.interrupt()
        let rel = tap.release(at: 10.1)
        #expect(!rel)
    }

    @Test func testReleaseWithoutPressIsNotATap() {
        var tap = ModifierTap()
        let rel = tap.release(at: 10)
        #expect(!rel)
    }
}
