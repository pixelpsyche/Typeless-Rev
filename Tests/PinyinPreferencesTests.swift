import CadenceCore
import Testing

@Suite struct PinyinPreferencesTests {
    @Test func testDefaultsKeepFuzzyOffAndPredictionOn() {
        #expect(!PinyinPreferences.default.fuzzyPinyin)
        #expect(PinyinPreferences.default.pinyinPrediction)
    }

    @Test func testCustomPatchYAMLWhenFuzzyOnCarriesManagedMarkerAndAllRules() {
        let yaml = PinyinPreferences.customPatchYAML(fuzzyPinyin: true)
        #expect(yaml != nil)
        guard let yaml else { return }
        #expect(SeedPolicy.isManaged(yaml))
        #expect(yaml.contains("speller/algebra/+:"))
        for rule in PinyinPreferences.fuzzyAlgebraRules {
            #expect(yaml.contains("- \(rule)"))
        }
    }

    @Test func testCustomPatchYAMLWhenFuzzyOffIsNil() {
        #expect(PinyinPreferences.customPatchYAML(fuzzyPinyin: false) == nil)
    }

    @Test func testSyncActionLifecycleForManagedFiles() {
        // Fresh user dir with fuzzy OFF -> nothing to write.
        #expect(PinyinPreferences.syncAction(existing: nil, fuzzyPinyin: false) == .unchanged)

        // Enabling fuzzy -> writes managed patch.
        let enableAction = PinyinPreferences.syncAction(existing: nil, fuzzyPinyin: true)
        guard case .write(let written) = enableAction else {
            Issue.record("expected .write when enabling fuzzy pinyin")
            return
        }
        #expect(SeedPolicy.isManaged(written))

        // Enabling again with identical file -> unchanged.
        #expect(PinyinPreferences.syncAction(existing: written, fuzzyPinyin: true) == .unchanged)

        // Stale managed patch -> rewritten.
        let stale = "\(SeedPolicy.managedMarker)\npatch:\n  speller/algebra/+:\n    - fuzz/^z/zh/\n"
        #expect(PinyinPreferences.syncAction(existing: stale, fuzzyPinyin: true) == .write(written))

        // Disabling fuzzy with managed patch present -> remove.
        #expect(PinyinPreferences.syncAction(existing: written, fuzzyPinyin: false) == .remove)
    }

    @Test func testSyncActionRespectsUserOwnedCustomPatch() {
        let userOwned = """
            # My custom Rime tweaks
            patch:
              menu/page_size: 9
            """
        #expect(PinyinPreferences.syncAction(existing: userOwned, fuzzyPinyin: true) == .keepUserFile)
        #expect(PinyinPreferences.syncAction(existing: userOwned, fuzzyPinyin: false) == .keepUserFile)
    }

    @Test func testStaleBuildArtifactsCoverPrismAndSchema() {
        #expect(PinyinPreferences.staleBuildArtifacts.contains("cadence_pinyin.prism.bin"))
        #expect(PinyinPreferences.staleBuildArtifacts.contains("cadence_pinyin.schema.yaml"))
    }
}
