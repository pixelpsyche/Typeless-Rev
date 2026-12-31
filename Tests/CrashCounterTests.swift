import Testing
import CadenceCore

@Suite struct CrashCounterTests {
    @Test func testOneDeadRunIsForgiven() {
        var counter = CrashCounter()
        let disabled = counter.previousRunDied()
        #expect(!disabled)
        #expect(counter.consecutive == 1)
    }

    @Test func testTwoDeadRunsInARowDisableLocalMLX() {
        var counter = CrashCounter()
        let first = counter.previousRunDied()
        let second = counter.previousRunDied()
        #expect(!first)
        #expect(second)
    }

    @Test func testSuccessfulRunResetsCount() {
        var counter = CrashCounter(consecutive: 1)
        counter.runSucceeded()
        #expect(counter.consecutive == 0)
        let disabled = counter.previousRunDied()
        #expect(!disabled)
    }

    @Test func testNegativeStoredValuesAreClamped() {
        #expect(CrashCounter(consecutive: -3).consecutive == 0)
    }
}
