import Foundation

/// Counts how many runs in a row died while the local MLX model was loading or generating.
///
/// The input method is its own process, so a native crash inside MLX cannot take a host app down,
/// but it does interrupt typing until macOS relaunches it. After `limit` dead runs in a row,
/// local MLX refinement is switched off cleanly so the IME never crash-loops.
public struct CrashCounter: Equatable, Sendable {
    public static let limit = 2

    public private(set) var consecutive: Int

    public init(consecutive: Int = 0) {
        self.consecutive = max(0, consecutive)
    }

    /// The previous run ended while MLX was active. Returns true once local MLX should be disabled.
    public mutating func previousRunDied() -> Bool {
        consecutive += 1
        return consecutive >= Self.limit
    }

    /// A local MLX refinement ran to completion without crashing.
    public mutating func runSucceeded() {
        consecutive = 0
    }
}
