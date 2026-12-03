// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RuntimeMacOS

@Suite(.timeLimit(.minutes(1)))
struct CallbackWaitTests {
    private struct Expired: Error, Equatable {}
    private struct Broken: Error, Equatable {}

    private enum Outcome: Equatable {
        case value(Int)
        case expired
        case cancelled
        case other
    }

    private static func outcome(of task: Task<Int, any Error>) async -> Outcome {
        do {
            return .value(try await task.value)
        } catch is Expired {
            return .expired
        } catch is CancellationError {
            return .cancelled
        } catch {
            return .other
        }
    }

    private func startWaiter(
        _ wait: CallbackWait<Int>, timeout: Duration?
    ) -> Task<Int, any Error> {
        Task { try await wait.wait(timeout: timeout) { Expired() } }
    }

    @Test
    func testFinishBeforeWaitReturnsTheValue() async throws {
        let wait = CallbackWait<Int>()
        let accepted = wait.finish(.success(7))
        let value = try await wait.wait(timeout: .seconds(5)) { Expired() }
        #expect(accepted)
        #expect(value == 7)
    }

    @Test
    func testFinishAfterWaitReturnsTheValue() async throws {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: .seconds(5))
        try await Task.sleep(for: .milliseconds(30))
        let accepted = wait.finish(.success(8))
        let value = try await task.value
        #expect(accepted)
        #expect(value == 8)
    }

    @Test
    func testTheSecondFinishLosesAndTheFirstValueStays() async throws {
        let wait = CallbackWait<Int>()
        let first = wait.finish(.success(1))
        let second = wait.finish(.success(2))
        let value = try await wait.wait(timeout: .seconds(5)) { Expired() }
        #expect(first)
        #expect(!second)
        #expect(value == 1)
    }

    @Test
    func testATimeoutThrowsTheErrorOfOnTimeout() async {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: .milliseconds(30))
        let outcome = await Self.outcome(of: task)
        #expect(outcome == .expired)
    }

    @Test
    func testCancellingTheWaiterThrowsCancellationWithinOneSecond() async {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: nil)
        try? await Task.sleep(for: .milliseconds(30))
        let clock = ContinuousClock()
        let start = clock.now
        task.cancel()
        let outcome = await Self.outcome(of: task)
        #expect(outcome == .cancelled)
        #expect(clock.now - start < .seconds(1))
    }

    @Test
    func testFinishAfterATimeoutReturnsFalse() async {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: .milliseconds(30))
        let outcome = await Self.outcome(of: task)
        let accepted = wait.finish(.success(3))
        #expect(outcome == .expired)
        #expect(!accepted)
    }

    @Test
    func testFinishAfterACancellationReturnsFalse() async {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: nil)
        try? await Task.sleep(for: .milliseconds(30))
        task.cancel()
        let outcome = await Self.outcome(of: task)
        let accepted = wait.finish(.success(3))
        #expect(outcome == .cancelled)
        #expect(!accepted)
    }

    @Test
    func testAFailureResultIsRethrown() async {
        let wait = CallbackWait<Int>()
        let accepted = wait.finish(.failure(Broken()))
        let thrown: (any Error)?
        do {
            _ = try await wait.wait(timeout: .seconds(5)) { Expired() }
            thrown = nil
        } catch {
            thrown = error
        }
        #expect(accepted)
        #expect(thrown is Broken)
    }

    @Test
    func testWithoutATimeoutTheWaitLastsUntilFinish() async throws {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: nil)
        try await Task.sleep(for: .milliseconds(150))
        let accepted = wait.finish(.success(9))
        let value = try await task.value
        #expect(accepted)
        #expect(value == 9)
    }

    @Test
    func testFinishTimeoutAndCancellationRacingYieldExactlyOneOutcome() async {
        for round in 0..<300 {
            let wait = CallbackWait<Int>()
            let task = startWaiter(wait, timeout: .milliseconds(2))
            let delay = Duration.microseconds(round % 5 * 700)
            let finisher = Task {
                try? await Task.sleep(for: delay)
                return wait.finish(.success(round))
            }
            let canceller = Task {
                try? await Task.sleep(for: delay)
                task.cancel()
            }
            let outcome = await Self.outcome(of: task)
            let accepted = await finisher.value
            await canceller.value
            switch outcome {
            case .value(let value):
                #expect(accepted)
                #expect(value == round)
            case .expired, .cancelled:
                #expect(!accepted)
            case .other:
                Issue.record("unexpected error in round \(round)")
            }
        }
    }

    @Test
    func testATaskCancelledBeforeWaitThrowsCancellation() async {
        let wait = CallbackWait<Int>()
        let task = Task<Int, any Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await wait.wait(timeout: .seconds(30)) { Expired() }
        }
        let outcome = await Self.outcome(of: task)
        #expect(outcome == .cancelled)
        #expect(!wait.finish(.success(1)))
    }

    @Test
    func testReturnsPromptlyWhenFinishBeatsALongTimeout() async throws {
        let wait = CallbackWait<Int>()
        let task = startWaiter(wait, timeout: .seconds(30))
        try await Task.sleep(for: .milliseconds(30))
        let clock = ContinuousClock()
        let start = clock.now
        wait.finish(.success(5))
        let value = try await task.value
        #expect(value == 5)
        #expect(clock.now - start < .milliseconds(900))
    }
}
