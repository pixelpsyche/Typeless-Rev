import Foundation

/// Pure configuration and Rime user-patch generation for Cadence's Pinyin preferences.
///
/// Fuzzy Pinyin (`zh/z`, `ch/c`, `sh/s`, `en/eng`, `in/ing`, `an/ang`) is opt-in (default OFF)
/// because unconditional fuzzy rules expand Rime's spelling prism and dilute exact-match ranking
/// for standard pinyin users. Common slip corrections stay enabled in `cadence_pinyin.schema.yaml`.
public struct PinyinPreferences: Equatable, Sendable {
    public var fuzzyPinyin: Bool
    public var pinyinPrediction: Bool

    public static let `default` = PinyinPreferences(fuzzyPinyin: false, pinyinPrediction: true)

    public init(fuzzyPinyin: Bool = false, pinyinPrediction: Bool = true) {
        self.fuzzyPinyin = fuzzyPinyin
        self.pinyinPrediction = pinyinPrediction
    }

    public static let customPatchFileName = "cadence_pinyin.custom.yaml"

    /// Build artifacts in `userDataDir/build/` that must be invalidated whenever the managed
    /// `cadence_pinyin.custom.yaml` changes so librime deterministically rebuilds or restores
    /// the spelling prism even when toggled within the same filesystem mtime second.
    public static let staleBuildArtifacts: [String] = [
        "cadence_pinyin.prism.bin",
        "cadence_pinyin.schema.yaml",
    ]

    public static let fuzzyAlgebraRules: [String] = [
        "fuzz/^([zcs])h/$1/",
        "fuzz/^([zcs])([^h])/$1h$2/",
        "fuzz/([ei])n$/$1ng/",
        "fuzz/([ei])ng$/$1n/",
        "fuzz/an$/ang/",
        "fuzz/ang$/an/",
    ]

    /// Returns the managed `cadence_pinyin.custom.yaml` content for `fuzzyPinyin`,
    /// or `nil` when fuzzy pinyin is off and no managed override is needed.
    public static func customPatchYAML(fuzzyPinyin: Bool) -> String? {
        guard fuzzyPinyin else { return nil }
        let rules = fuzzyAlgebraRules.map { "    - \($0)" }.joined(separator: "\n")
        return """
            \(SeedPolicy.managedMarker)
            # Managed by Cadence for opt-in Fuzzy Pinyin. Delete the first line above to customize freely.
            patch:
              speller/algebra/+:
            \(rules)

            """
    }

    public enum PatchSyncAction: Equatable, Sendable {
        /// Write or update the managed `cadence_pinyin.custom.yaml`.
        case write(String)
        /// Remove the managed `cadence_pinyin.custom.yaml` (fuzzy turned off).
        case remove
        /// Existing file lacks the managed marker; leave user customizations untouched.
        case keepUserFile
        /// Disk state already matches the requested preference.
        case unchanged
    }

    /// Computes what filesystem action is needed to sync `cadence_pinyin.custom.yaml`
    /// without clobbering a user-edited file.
    public static func syncAction(existing: String?, fuzzyPinyin: Bool) -> PatchSyncAction {
        if let existing, !SeedPolicy.isManaged(existing) {
            return .keepUserFile
        }
        if let desired = customPatchYAML(fuzzyPinyin: fuzzyPinyin) {
            return existing == desired ? .unchanged : .write(desired)
        }
        return existing == nil ? .unchanged : .remove
    }
}
