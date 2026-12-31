import Foundation

/// Decides the mode a text field gets when it gains focus under the "Always Start in English" policy.
///
/// System UI such as Control Center can take input for a moment, so the field is deactivated
/// and activated again. Resetting then silently dropped Chinese, and the user's next switch press
/// only brought it back.
public struct FocusBounce {
    /// Focus back within this long counts as a bounce, not a new visit.
    public static let window: TimeInterval = 3

    private var lostAt: TimeInterval?

    public init() {}

    public mutating func deactivated(at time: TimeInterval) {
        lostAt = time
    }

    /// The mode to start in. `current` is what the field had when it lost focus.
    public mutating func modeOnActivation(current: InputMode, at time: TimeInterval) -> InputMode {
        defer { lostAt = nil }
        guard let lostAt, time - lostAt < Self.window else { return .english }
        return current
    }
}
