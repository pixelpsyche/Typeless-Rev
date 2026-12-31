import AppKit
import Testing
import CadenceCore

@Suite struct ShiftTapDetectorTests {
    private let leftBit: UInt = 0x02
    private let rightBit: UInt = 0x04

    private func shiftFlags(_ bits: UInt, extra: NSEvent.ModifierFlags = []) -> NSEvent.ModifierFlags {
        NSEvent.ModifierFlags(rawValue: NSEvent.ModifierFlags.shift.rawValue | extra.rawValue | bits)
    }

    @Test func testCleanLeftShiftTapSwitches() {
        var detector = ShiftTapDetector(side: .left)
        let press = detector.flagsChanged(keyCode: 56, flags: shiftFlags(leftBit), at: 1.0)
        #expect(!press)
        let release = detector.flagsChanged(keyCode: 56, flags: [], at: 1.15)
        #expect(release)
    }

    @Test func testLongHoldDoesNotSwitch() {
        var detector = ShiftTapDetector(side: .left)
        let press = detector.flagsChanged(keyCode: 56, flags: shiftFlags(leftBit), at: 1.0)
        #expect(!press)
        let release = detector.flagsChanged(keyCode: 56, flags: [], at: 1.5)
        #expect(!release)
    }

    @Test func testInterruptedByLetterIsTypingNotTap() {
        var detector = ShiftTapDetector(side: .left)
        let press = detector.flagsChanged(keyCode: 56, flags: shiftFlags(leftBit), at: 1.0)
        #expect(!press)
        detector.interrupt()
        let release = detector.flagsChanged(keyCode: 56, flags: [], at: 1.1)
        #expect(!release)
    }

    @Test func testRightShiftIgnoredWhenWatchingLeftShift() {
        var detector = ShiftTapDetector(side: .left)
        let press = detector.flagsChanged(keyCode: 60, flags: shiftFlags(rightBit), at: 1.0)
        #expect(!press)
        let release = detector.flagsChanged(keyCode: 60, flags: [], at: 1.1)
        #expect(!release)
    }

    @Test func testRightShiftTapWorksWhenConfigured() {
        var detector = ShiftTapDetector(side: .right)
        let press = detector.flagsChanged(keyCode: 60, flags: shiftFlags(rightBit), at: 2.0)
        #expect(!press)
        let release = detector.flagsChanged(keyCode: 60, flags: [], at: 2.2)
        #expect(release)
    }

    @Test func testChordWithCommandOrOppositeShiftCancelsTap() {
        var detector = ShiftTapDetector(side: .left)
        let p1 = detector.flagsChanged(keyCode: 56, flags: shiftFlags(leftBit), at: 1.0)
        let p2 = detector.flagsChanged(keyCode: 55, flags: shiftFlags(leftBit, extra: .command), at: 1.05)
        let p3 = detector.flagsChanged(keyCode: 56, flags: [], at: 1.1)
        #expect(!p1 && !p2 && !p3)

        let q1 = detector.flagsChanged(keyCode: 56, flags: shiftFlags(leftBit), at: 2.0)
        let q2 = detector.flagsChanged(keyCode: 60, flags: shiftFlags(leftBit | rightBit), at: 2.05)
        let q3 = detector.flagsChanged(keyCode: 56, flags: [], at: 2.1)
        #expect(!q1 && !q2 && !q3)
    }
}
