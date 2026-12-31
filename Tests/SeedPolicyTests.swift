import Testing
import CadenceCore

@Suite struct SeedPolicyTests {
    private let bundled = "\(SeedPolicy.managedMarker)\npatch:\n  a: 2\n"

    @Test func testMissingFileIsInstalled() {
        #expect(SeedPolicy.shouldInstall(existing: nil, bundled: bundled))
    }

    @Test func testStaleManagedFileIsRefreshed() {
        let old = "\(SeedPolicy.managedMarker)\npatch:\n  a: 1\n"
        #expect(SeedPolicy.shouldInstall(existing: old, bundled: bundled))
    }

    @Test func testLegacyTypelessManagedFileIsMigrated() {
        let legacy = "# managed-by: typeless-rev\npatch:\n  schema_list:\n    - schema: typeless_pinyin\n"
        #expect(SeedPolicy.isManaged(legacy))
        #expect(SeedPolicy.shouldInstall(existing: legacy, bundled: bundled))
    }

    @Test func testCurrentManagedFileIsLeftAlone() {
        #expect(!(SeedPolicy.shouldInstall(existing: bundled, bundled: bundled)))
    }

    @Test func testFileWithoutTheMarkerIsTheUsersOwn() {
        #expect(!(SeedPolicy.shouldInstall(existing: "patch:\n  a: 1\n", bundled: bundled)))
        // Deleting the marker line, but leaving it further down, does not count.
        #expect(!(SeedPolicy.shouldInstall(existing: "patch:\n\(SeedPolicy.managedMarker)\n", bundled: bundled)))
    }

    @Test func testUneditedFirstReleaseFileIsMigrated() {
        #expect(SeedPolicy.shouldInstall(existing: SeedPolicy.legacyDefaultCustom, bundled: bundled))
        #expect(!(SeedPolicy.shouldInstall(existing: SeedPolicy.legacyDefaultCustom + "# mine\n", bundled: bundled)))
    }

    @Test func testMarkerToleratesTrailingSpaces() {
        #expect(SeedPolicy.isManaged("\(SeedPolicy.managedMarker)  \nx"))
    }
}
