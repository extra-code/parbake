// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// A one-shot result that one task waits for, with a timeout and cancellation.
///
/// `@unchecked Sendable`: `lock` guards every mutable property.
final class CallbackWait<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    /// Set by the first of `finish`, the timeout and the cancellation; it ends every later attempt.
    private var outcome: Result<Value, any Error>?
    private var continuation: CheckedContinuation<Result<Value, any Error>, Never>?
    private var isWaiting = false

    init() {}

    /// Records `result` for the waiter; the first call wins and returns true, later calls return false.
    @discardableResult
    func finish(_ result: Result<Value, any Error>) -> Bool {
        decide(result)
    }

    /// Waits for `finish`, `timeout`, or cancellation of the calling task.
    ///
    /// - Throws: `onTimeout()` when `timeout` passes first, `CancellationError` when the task is cancelled first,
    ///   or the error of a failed result.
    func wait(timeout: Duration?, onTimeout: @escaping @Sendable () -> any Error) async throws -> Value {
        let alreadyWaiting = lock.withLock {
            let busy = isWaiting
            isWaiting = true
            return busy
        }
        assert(!alreadyWaiting, "CallbackWait supports one waiter at a time")
        defer { lock.withLock { isWaiting = false } }

        let result = await withTaskGroup(of: Void.self) { group in
            if let timeout {
                group.addTask {
                    do {
                        try await Task.sleep(for: timeout)
                    } catch {
                        return
                    }
                    self.decide(.failure(onTimeout()))
                }
            }
            let result = await self.suspend()
            group.cancelAll()
            return result
        }
        return try result.get()
    }

    /// Stores `result` as the outcome unless one exists, and resumes the waiter; false when an outcome existed.
    @discardableResult
    private func decide(_ result: Result<Value, any Error>) -> Bool {
        // Whoever stores the outcome takes the continuation, so it is resumed once.
        let (accepted, pending): (Bool, CheckedContinuation<Result<Value, any Error>, Never>?) = lock.withLock {
            guard outcome == nil else {
                return (false, nil)
            }
            outcome = result
            let pending = continuation
            continuation = nil
            return (true, pending)
        }
        pending?.resume(returning: result)
        return accepted
    }

    /// Suspends until an outcome exists; a cancellation of the task becomes the outcome.
    private func suspend() async -> Result<Value, any Error> {
        await withTaskCancellationHandler {
            await withCheckedContinuation { (cc: CheckedContinuation<Result<Value, any Error>, Never>) in
                // Stores the continuation only while no outcome exists; otherwise resumes here, once.
                let existing: Result<Value, any Error>? = lock.withLock {
                    if let outcome {
                        return outcome
                    }
                    if Task.isCancelled {
                        outcome = .failure(CancellationError())
                        return outcome
                    }
                    continuation = cc
                    return nil
                }
                if let existing {
                    cc.resume(returning: existing)
                }
            }
        } onCancel: {
            decide(.failure(CancellationError()))
        }
    }
}
