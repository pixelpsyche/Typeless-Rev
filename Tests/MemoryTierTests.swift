import Testing
import CadenceCore

@Suite struct MemoryTierTests {
    @Test func testStartsAtZero() {
        var tracker = MemoryTierTracker()
        tracker.update(.normal, at: 0)
        #expect(tracker.tier == 0)
    }

    @Test func testWarningAndCriticalStepUpToOne() {
        var tracker = MemoryTierTracker()
        tracker.update(.warning, at: 100)
        #expect(tracker.tier == 1)

        var criticalTracker = MemoryTierTracker()
        criticalTracker.update(.critical, at: 5)
        #expect(criticalTracker.tier == 1)
    }

    @Test func testFallingBackToWarningKeepsTierOne() {
        var tracker = MemoryTierTracker()
        tracker.update(.critical, at: 0)
        tracker.update(.warning, at: 10)
        #expect(tracker.tier == 1)
    }

    @Test func testRecoversOnlyAfterNormalLasts() {
        var tracker = MemoryTierTracker()
        tracker.update(.warning, at: 0)
        tracker.update(.normal, at: 50)
        #expect(tracker.tier == 1)
        tracker.tick(at: 139)
        #expect(tracker.tier == 1)
        tracker.tick(at: 140)
        #expect(tracker.tier == 0)
    }

    @Test func testABriefDipKeepsTheTier() {
        var tracker = MemoryTierTracker()
        tracker.update(.warning, at: 0)
        tracker.update(.normal, at: 10)
        tracker.update(.warning, at: 20)
        #expect(tracker.tier == 1)
    }

    @Test func testCanLoadKeepsAReserve() {
        let total: Int64 = 16_000_000_000
        #expect(MemoryBudget.canLoad(bytes: 5_300_000_000, freePercent: 44, totalBytes: total))
        #expect(!(MemoryBudget.canLoad(bytes: 5_300_000_000, freePercent: 30, totalBytes: total)))
        #expect(MemoryBudget.canLoad(bytes: 0, freePercent: 5, totalBytes: total))
        #expect(!(MemoryBudget.canLoad(bytes: 1, freePercent: 5, totalBytes: total)))
    }
}
