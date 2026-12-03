// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RuntimeMacOS

@Suite(.timeLimit(.minutes(1)))
struct VsockAcceptorTests {
    /// A pipe whose write end is a handle that closes it when released; the read end stays with the test.
    private final class Pipe {
        let readEnd: Int32
        private let writeEnd: Int32

        init() throws {
            var descriptors: [Int32] = [0, 0]
            try #require(pipe(&descriptors) == 0)
            readEnd = descriptors[0]
            writeEnd = descriptors[1]
            _ = fcntl(readEnd, F_SETFL, O_NONBLOCK)
            // A child another test spawns meanwhile drops its copy of both ends at exec.
            _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
            _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)
        }

        deinit {
            close(readEnd)
        }

        func makeWriteHandle() -> FileHandle {
            FileHandle(fileDescriptor: writeEnd, closeOnDealloc: true)
        }

        /// True once every holder of the write end has closed it, which a read shows as end of file.
        ///
        /// A child another test spawns while the pipe exists holds a copy of the write end until its `exec` runs, so
        /// the check waits for the hang-up instead of reading once.
        func isWriteEndClosed() -> Bool {
            var event = pollfd(fd: readEnd, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, 10_000) == 1 else {
                return false
            }
            var byte: UInt8 = 0
            return read(readEnd, &byte, 1) == 0
        }
    }

    @Test
    func testEarlyConnectionIsReturned() async throws {
        let acceptor = VsockAcceptor()
        let pipe = try Pipe()
        let handle = pipe.makeWriteHandle()
        let descriptor = handle.fileDescriptor

        #expect(acceptor.finish(.success(handle)))
        let accepted = try await acceptor.connection(timeout: .seconds(30), port: 7)

        #expect(accepted.fileDescriptor == descriptor)
    }

    @Test
    func testConnectionDuringTheWaitReturnsPromptly() async throws {
        let acceptor = VsockAcceptor()
        let pipe = try Pipe()
        let handle = pipe.makeWriteHandle()
        let descriptor = handle.fileDescriptor

        let waiter = Task { try await acceptor.connection(timeout: .seconds(30), port: 7) }
        try await Task.sleep(for: .milliseconds(100))
        let clock = ContinuousClock()
        let start = clock.now
        acceptor.finish(.success(handle))
        let accepted = try await waiter.value

        #expect(accepted.fileDescriptor == descriptor)
        #expect(clock.now - start < .seconds(2))
    }

    @Test
    func testNoConnectionTimesOutWithThePort() async throws {
        let acceptor = VsockAcceptor()

        do {
            _ = try await acceptor.connection(timeout: .milliseconds(100), port: 4242)
            Issue.record("expected a timeout")
        } catch let failure as RuntimeFailure {
            #expect(failure == .timeout("the guest did not connect to vsock port 4242"))
        }
    }

    @Test
    func testCancellationThrowsCancellationError() async throws {
        let acceptor = VsockAcceptor()
        let waiter = Task { try await acceptor.connection(timeout: .seconds(30), port: 7) }
        try await Task.sleep(for: .milliseconds(100))
        let clock = ContinuousClock()
        let start = clock.now

        waiter.cancel()
        do {
            _ = try await waiter.value
            Issue.record("expected a cancellation")
        } catch is CancellationError {
        }

        #expect(clock.now - start < .seconds(1))
    }

    @Test
    func testConnectionAfterTheTimeoutIsClosed() async throws {
        let acceptor = VsockAcceptor()
        let pipe = try Pipe()
        _ = try? await acceptor.connection(timeout: .milliseconds(50), port: 7)

        do {
            let handle = pipe.makeWriteHandle()
            #expect(!acceptor.finish(.success(handle)))
        }

        #expect(pipe.isWriteEndClosed())
    }

    @Test
    func testSecondConnectionIsClosed() async throws {
        let acceptor = VsockAcceptor()
        let first = try Pipe()
        let second = try Pipe()
        let firstHandle = first.makeWriteHandle()
        acceptor.finish(.success(firstHandle))

        do {
            let secondHandle = second.makeWriteHandle()
            #expect(!acceptor.finish(.success(secondHandle)))
        }

        #expect(second.isWriteEndClosed())
        let accepted = try await acceptor.connection(timeout: .seconds(30), port: 7)
        #expect(accepted === firstHandle)
    }
}
