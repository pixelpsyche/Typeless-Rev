import Foundation

/// Numeric semantic version comparison for GitHub Releases (`1.2.0`, `v2.0.1`, `2`).
public enum AppVersion {
    /// Returns `true` strictly when both strings are valid numeric dot-separated versions
    /// (with an optional leading `v`/`V`) and `candidate` is newer than `current`.
    /// Pre-releases, suffixes (`2.1.0-beta`), downgrades, and non-numeric strings return `false`.
    public static func isVersion(_ candidate: String, newerThan current: String) -> Bool {
        guard let lhs = components(of: candidate), let rhs = components(of: current) else {
            return false
        }
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let a = index < lhs.count ? lhs[index] : 0
            let b = index < rhs.count ? rhs[index] : 0
            if a != b {
                return a > b
            }
        }
        return false
    }

    /// Parses a dotted numeric version (`"v2.0.1"` -> `[2, 0, 1]`), returning `nil` on invalid input.
    public static func components(of raw: String) -> [Int]? {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var numbers: [Int] = []
        numbers.reserveCapacity(parts.count)
        for part in parts {
            guard !part.isEmpty, part.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Int(part) else {
                return nil
            }
            numbers.append(value)
        }
        return numbers
    }
}
