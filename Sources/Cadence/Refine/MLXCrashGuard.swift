import CadenceCore
import Foundation

/// Notices when the previous run died inside MLX model loading or inference, and disables local
/// MLX refinement if crashes repeat (see `CrashCounter`) so the IME never crash-loops.
///
/// A marker file exists strictly while MLX is loading or generating; a native crash leaves it
/// behind and the next launch increments the consecutive crash counter.
final class MLXCrashGuard: @unchecked Sendable {
    static let shared = MLXCrashGuard()

    private let marker: URL
    private let lock = NSLock()
    private var active = 0

    private init() {
        let marker = AppPaths.mlxCrashMarker
        try? FileManager.default.createDirectory(
            at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
        self.marker = marker
    }

    /// Call once at launch. Returns true if local MLX refinement was just switched off.
    @discardableResult
    func recoverFromPreviousRun() -> Bool {
        guard FileManager.default.fileExists(atPath: marker.path) else { return false }
        try? FileManager.default.removeItem(at: marker)
        var counter = CrashCounter(consecutive: VoiceSettings.mlxCrashes)
        let disable = counter.previousRunDied()
        VoiceSettings.setMLXCrashes(counter.consecutive)
        Log.mlx.error("previous run died inside MLX (\(counter.consecutive) in a row)")
        if disable {
            if VoiceSettings.refinementEngine == .localMLX {
                VoiceSettings.setRefinementEngine(.off)
            }
            VoiceSettings.setMLXDisabledByCrash(true)
            Log.mlx.error("local MLX refinement disabled after repeated native crashes")
        }
        return disable
    }

    /// Wrap model load and each generation in `begin()` / `end(succeeded:)`.
    func begin() {
        lock.lock()
        defer { lock.unlock() }
        active += 1
        if active == 1 {
            try? FileManager.default.createDirectory(
                at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: marker.path, contents: Data())
        }
    }

    /// Pass `succeeded: true` after a completed generation (not just a load) to reset the counter.
    func end(succeeded: Bool = false) {
        lock.lock()
        active = max(0, active - 1)
        if active == 0 {
            try? FileManager.default.removeItem(at: marker)
        }
        lock.unlock()
        if succeeded {
            if VoiceSettings.mlxCrashes != 0 { VoiceSettings.setMLXCrashes(0) }
            if VoiceSettings.mlxDisabledByCrash { VoiceSettings.setMLXDisabledByCrash(false) }
        }
    }
}
