import Carbon
import Foundation

/// Registers the bundle with Text Input Sources and enables its input modes so a
/// freshly copied build shows up in System Settings > Keyboard > Input Sources.
enum InputSourceRegistration {
    static func register() -> Int32 {
        let status = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
        guard status == noErr else {
            print("TISRegisterInputSource failed: OSStatus \(status)")
            return 1
        }

        let filter = [kTISPropertyBundleID as String: AppPaths.bundleID] as CFDictionary
        guard let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource],
            !sources.isEmpty
        else {
            print("registered, but no input sources were found for \(AppPaths.bundleID)")
            return 1
        }

        var failed = false
        for source in sources {
            let enableStatus = TISEnableInputSource(source)
            let id = string(source, kTISPropertyInputSourceID) ?? "?"
            let type = string(source, kTISPropertyInputSourceType) ?? "?"
            print("\(enableStatus == noErr ? "enabled" : "FAILED (\(enableStatus))")  \(id)  [\(type)]")
            failed = failed || enableStatus != noErr
        }
        return failed ? 1 : 0
    }

    static let legacySourceIDs = [
        "com.nyaaorick.inputmethod.TypelessRev.Hans",
        "com.nyaaorick.inputmethod.TypelessRev.English",
    ]

    /// Disables legacy input source entries if still registered.
    static func disableLegacy() -> Int32 {
        for legacyID in legacySourceIDs {
            let filter = [kTISPropertyInputSourceID as String: legacyID] as CFDictionary
            let sources = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] ?? []
            for source in sources {
                let status = TISDisableInputSource(source)
                print("\(status == noErr ? "disabled" : "FAILED (\(status))")  \(legacyID)")
            }
        }
        return 0
    }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
}
