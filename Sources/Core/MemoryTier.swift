import Foundation

/// macOS's system-wide memory pressure: green, yellow, and red in Activity Monitor.
public enum MemoryPressure: String, Equatable, Sendable {
    case normal, warning, critical
}

/// How far optional on-device refinement models step down under memory pressure:
///
/// - 0: Local MLX model allowed (as the user chose).
/// - 1: Local MLX model unloaded (raw Apple speech or external CLI handles final text).
///
/// Escalates immediately on warning or critical pressure, and recovers only after
/// `recoverAfter` of sustained normal pressure so brief dips do not thrash weights.
public struct MemoryTierTracker: Equatable, Sendable {
    /// Normal pressure for this long brings the tier back to 0.
    public static let recoverAfter: TimeInterval = 90
    public static let maximum = 1

    public private(set) var tier = 0
    public private(set) var pressure = MemoryPressure.normal
    /// When `pressure` took its current value.
    private var since: TimeInterval = 0

    public init() {}

    /// Records a pressure reading taken at `now` (seconds on any monotonic clock).
    public mutating func update(_ pressure: MemoryPressure, at now: TimeInterval) {
        if pressure != self.pressure {
            self.pressure = pressure
            since = now
        }
        tick(at: now)
    }

    /// Re-evaluates time-based recovery; call periodically.
    public mutating func tick(at now: TimeInterval) {
        let lasted = now - since
        switch pressure {
        case .critical, .warning:
            tier = 1
        case .normal:
            if lasted >= Self.recoverAfter { tier = 0 }
        }
    }
}

public enum MemoryBudget {
    /// The percentage of RAM that must still be free after a model loads. Small on purpose: the
    /// free percentage leaves out memory macOS can reclaim cheaply, so a larger reserve would refuse
    /// loads that are fine. The pressure signal covers the rest.
    public static let reservePercent: Int64 = 5

    /// True when loading `bytes` leaves at least `reservePercent` of `totalBytes` free, given the
    /// system's free-memory percentage (`kern.memorystatus_level`).
    public static func canLoad(bytes: Int64, freePercent: Int, totalBytes: Int64) -> Bool {
        let free = totalBytes / 100 * Int64(max(0, min(100, freePercent)))
        return free - bytes >= totalBytes / 100 * reservePercent
    }
}
