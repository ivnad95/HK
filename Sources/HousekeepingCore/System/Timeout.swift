import os

/// `work`'s value, or nil once `limit` has passed. A task group would wait for `work` to finish even after the
/// deadline (a blocking `Process` ignores cancellation), so this races two unstructured tasks on one continuation.
/// Both `lsof` reads use it (`WorkInProgress.snapshot`, `OpenFiles.snapshot`): a late answer is dropped, not awaited.
func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async -> T?) async -> T? {
    await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
        let resumed = OSAllocatedUnfairLock(initialState: false)
        @Sendable func finish(_ value: T?) {
            let first = resumed.withLock { done -> Bool in
                if done { return false }
                done = true
                return true
            }
            if first { continuation.resume(returning: value) }
        }
        Task { finish(await work()) }
        Task {
            try? await Task.sleep(for: limit)
            finish(nil)
        }
    }
}
