import CadenceCore
import Foundation

/// Steps optional on-device MLX refinement models down when macOS reports memory pressure, and
/// lets them back up once normal pressure has lasted (`MemoryTierTracker`).
///
/// - Tier 0: Local MLX model allowed.
/// - Tier 1: Local MLX model unloaded (raw Apple speech or external CLI handles final text).
final class MemoryGovernor {
    static let shared = MemoryGovernor()

    /// What engines read: 0 when auto-downgrade is off. Read from any thread.
    nonisolated(unsafe) private(set) static var tier = 0

    private var tracker = MemoryTierTracker()
    private var source: DispatchSourceMemoryPressure?
    private var timer: Timer?

    func start() {
        guard source == nil else { return }
        tracker.update(Self.currentPressure(), at: Self.now)
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let event = source?.data else { return }
            let pressure: MemoryPressure =
                event.contains(.critical) ? .critical : event.contains(.warning) ? .warning : .normal
            Log.app.info("memory pressure: \(pressure.rawValue, privacy: .public)")
            tracker.update(pressure, at: Self.now)
            apply()
        }
        source.resume()
        self.source = source
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            tracker.tick(at: Self.now)
            apply()
        }
        apply()
    }

    func settingChanged() {
        apply()
    }

    static func canLoad(bytes: Int64) -> Bool {
        guard VoiceSettings.autoDowngrade else { return true }
        return MemoryBudget.canLoad(
            bytes: bytes, freePercent: sysctlInt("kern.memorystatus_level") ?? 100,
            totalBytes: Int64(ProcessInfo.processInfo.physicalMemory))
    }

    private func apply() {
        var target = VoiceSettings.autoDowngrade ? tracker.tier : 0
        // `defaults write com.nyaaorick.inputmethod.Cadence memoryTierOverride N` forces a tier for testing.
        if let forced = UserDefaults.standard.object(forKey: "memoryTierOverride") as? Int {
            target = max(0, min(MemoryTierTracker.maximum, forced))
        }
        let old = Self.tier
        guard target != old else { return }
        Self.tier = target
        var unloaded: [String] = []
        if target >= 1, old < 1 {
            Task { await MLXRefiner.shared.unload() }
            unloaded.append("mlx")
        }
        Log.app.info(
            "memory: tier \(old) -> \(target) (\(self.tracker.pressure.rawValue, privacy: .public)), unloaded \(unloaded.isEmpty ? "nothing" : unloaded.joined(separator: ", "), privacy: .public)")
        NotificationCenter.default.post(name: .memoryTierChanged, object: nil)
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private static func currentPressure() -> MemoryPressure {
        switch sysctlInt("kern.memorystatus_vm_pressure_level") {
        case 4: return .critical
        case 2: return .warning
        default: return .normal
        }
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}

extension Notification.Name {
    static let memoryTierChanged = Notification.Name("CadenceMemoryTierChanged")
}
