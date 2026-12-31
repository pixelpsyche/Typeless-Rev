import Foundation

public enum SeedPolicy {
    /// First line of a seed file the app may refresh. Deleting it keeps a user's own copy.
    public static let managedMarker = "# managed-by: cadence"

    /// Previous marker recognized for seamless upgrade.
    public static let legacyManagedMarkers: Set<String> = ["# managed-by: typeless-rev"]

    /// An unedited first-release `default.custom.yaml`, written before managed markers existed.
    public static let legacyDefaultCustom = """
        # Typeless-Rev defaults. Copied into the Rime user data directory on first run
        # and never overwritten afterwards, so edit it freely.
        patch:
          schema_list:
            - schema: luna_pinyin_simp
            - schema: luna_pinyin

        """

    /// Whether the bundled seed file should be written over what is in the user data directory.
    /// A missing file is always written; an existing one only when it is still managed and stale.
    public static func shouldInstall(existing: String?, bundled: String) -> Bool {
        guard let existing else { return true }
        return (isManaged(existing) || existing == legacyDefaultCustom) && existing != bundled
    }

    public static func isManaged(_ contents: String) -> Bool {
        let firstLine = contents.prefix(while: { $0 != "\n" }).trimmingCharacters(in: .whitespaces)
        return firstLine == managedMarker || legacyManagedMarkers.contains(firstLine)
    }
}
