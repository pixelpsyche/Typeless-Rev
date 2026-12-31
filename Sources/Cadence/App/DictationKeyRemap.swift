import Foundation

/// Turns the microphone key (F5 on recent Mac keyboards) into F18 with `hidutil`, so that pressing
/// it reaches the input method instead of starting the system's own dictation.
///
/// The mapping lives in the HID system, not in a file: it lasts until logout, so the app applies it
/// again at every launch while the dictation key is chosen. Other entries in the user's mapping are
/// kept; only this one is added or removed.
enum DictationKeyRemap {
    /// Consumer page 0x0C, usage 0xCF (Voice Command): what the microphone key sends.
    static let microphoneUsage: UInt64 = 0xC_0000_00CF
    /// Keyboard page 0x07, usage 0x6D: F18, which no Mac keyboard has.
    static let f18Usage: UInt64 = 0x7_0000_006D

    private static let source = "HIDKeyboardModifierMappingSrc"
    private static let destination = "HIDKeyboardModifierMappingDst"

    /// Matches the mapping to the chosen key. Runs `hidutil` off the main thread.
    static func sync(enabled: Bool = VoiceSettings.pushToTalkKey == .dictationKey) {
        DispatchQueue.global(qos: .utility).async { apply(enabled) }
    }

    private static func apply(_ enabled: Bool) {
        guard var mapping = currentMapping() else { return }
        let present = mapping.contains { ($0[source] as? NSNumber)?.uint64Value == microphoneUsage }
        guard present != enabled else { return }
        mapping.removeAll { ($0[source] as? NSNumber)?.uint64Value == microphoneUsage }
        if enabled {
            mapping.append([source: NSNumber(value: microphoneUsage), destination: NSNumber(value: f18Usage)])
        }
        let json: [String: Any] = ["UserKeyMapping": mapping]
        guard let data = try? JSONSerialization.data(withJSONObject: json), let text = String(data: data, encoding: .utf8)
        else { return }
        if run(["property", "--set", text]) != nil {
            Log.app.info("dictation key \(enabled ? "now sends F18" : "restored", privacy: .public)")
        }
    }

    /// The user's current mapping; nil when `hidutil` cannot be read.
    private static func currentMapping() -> [[String: Any]]? {
        guard let output = run(["property", "--get", "UserKeyMapping"]) else { return nil }
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "(null)" || trimmed.isEmpty { return [] }
        // hidutil prints an old-style property list.
        guard let data = trimmed.data(using: .utf8),
            let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]]
        else {
            Log.app.error("dictation key: could not read the key mapping: \(trimmed, privacy: .public)")
            return nil
        }
        // Old-style plists hold numbers as strings.
        return list.map { entry in
            entry.mapValues { value in
                if let string = value as? String, let number = UInt64(string) { return NSNumber(value: number) }
                return value
            }
        }
    }

    /// Standard output, or nil when the command failed.
    private static func run(_ arguments: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/hidutil")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            Log.app.error("dictation key: hidutil failed to run: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            Log.app.error("dictation key: hidutil exited with \(process.terminationStatus)")
            return nil
        }
        return String(data: data, encoding: .utf8)
    }
}
