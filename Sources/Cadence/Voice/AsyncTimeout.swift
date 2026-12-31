import Foundation

/// Runs `work` and returns its result, or nil once `timeout` passes. Returns at the
/// timeout even if `work` is slow to notice cancellation.
func firstResult<T: Sendable>(timeout: Duration, _ work: @escaping @Sendable () async -> T?) async -> T? {
    await withCheckedContinuation { continuation in
        let gate = OnceGate()
        let job = Task {
            let result = await work()
            if gate.claim() { continuation.resume(returning: result) }
        }
        Task {
            try? await Task.sleep(for: timeout)
            job.cancel()
            if gate.claim() { continuation.resume(returning: nil) }
        }
    }
}

private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if claimed { return false }
        claimed = true
        return true
    }
}
