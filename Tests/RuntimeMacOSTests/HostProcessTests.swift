// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import RuntimeMacOS

@Suite(.timeLimit(.minutes(1)))
struct HostProcessTests {
    private static let sh = URL(fileURLWithPath: "/bin/sh")

    private func shell(
        _ script: String, environment: [String: String]? = nil, input: Data? = nil, stdout: HostProcess.Stream = .capture,
        stderr: HostProcess.Stream = .capture, timeout: Duration? = nil
    ) async throws -> ProcessOutput {
        try await HostProcess.run(
            Self.sh, arguments: ["-c", script], environment: environment, input: input, stdout: stdout, stderr: stderr,
            timeout: timeout)
    }

    @Test
    func testTheExitStatusAndBothStreamsAreReturned() async throws {
        let result = try await shell("echo out; echo err >&2; exit 7")
        #expect(result.status == 7)
        #expect(String(decoding: result.output, as: UTF8.self) == "out\n")
        #expect(String(decoding: result.errorOutput, as: UTF8.self) == "err\n")
        #expect(!result.timedOut)
    }

    @Test
    func testLargeOutputOnBothStreamsWithInputDoesNotDeadlock() async throws {
        let input = Data(repeating: 0x61, count: 300_000)
        let result = try await HostProcess.run(
            URL(fileURLWithPath: "/usr/bin/tee"), arguments: ["/dev/stderr"], input: input, timeout: .seconds(30))
        #expect(result.status == 0)
        #expect(result.output == input)
        #expect(result.errorOutput == input)
    }

    @Test
    func testInputTheChildIgnoresNeitherBlocksNorFails() async throws {
        let input = Data(repeating: 0x62, count: 1_000_000)
        let result = try await shell("echo done", input: input, timeout: .seconds(30))
        #expect(result.status == 0)
        #expect(String(decoding: result.output, as: UTF8.self) == "done\n")
    }

    @Test
    func testDiscardedStreamsAreNotCaptured() async throws {
        let result = try await shell("echo out; echo err >&2", stdout: .discard, stderr: .discard)
        #expect(result.status == 0)
        #expect(result.output.isEmpty)
        #expect(result.errorOutput.isEmpty)
    }

    @Test
    func testAGivenEnvironmentReplacesTheInheritedOne() async throws {
        let result = try await HostProcess.run(
            URL(fileURLWithPath: "/usr/bin/env"), arguments: [], environment: ["PARBAKE_TEST": "1"])
        #expect(String(decoding: result.output, as: UTF8.self) == "PARBAKE_TEST=1\n")
    }

    @Test
    func testAnInheritedEnvironmentKeepsThePath() async throws {
        let result = try await shell("test -n \"$PATH\"")
        #expect(result.status == 0)
    }

    @Test
    func testATimeoutStopsTheChildWithSIGTERM() async throws {
        let result = try await shell("exec sleep 30", timeout: .milliseconds(200))
        #expect(result.timedOut)
        #expect(result.status == 128 + SIGTERM)
    }

    @Test
    func testATimeoutOfZeroStopsTheChild() async throws {
        let result = try await shell("exec sleep 30", timeout: .zero)
        #expect(result.timedOut)
        #expect(result.status == 128 + SIGTERM)
    }

    /// The timer can fire before `sh` installs the trap, so either signal may end the child; the deterministic
    /// kill case is the cancellation test below.
    @Test
    func testATimeoutStopsAChildThatIgnoresSIGTERM() async throws {
        let result = try await shell("trap '' TERM; exec sleep 30", timeout: .milliseconds(500))
        #expect(result.timedOut)
        #expect(!result.outputTruncated)
        #expect(!result.errorOutputTruncated)
        #expect([128 + SIGKILL, 128 + SIGTERM].contains(result.status))
    }

    @Test
    func testCancellingTheTaskStopsTheChild() async throws {
        let task = Task {
            try await HostProcess.run(Self.sh, arguments: ["-c", "exec sleep 30"])
        }
        task.cancel()
        let result = try await task.value
        #expect(!result.timedOut)
        #expect(result.status == 128 + SIGTERM)
    }

    @Test
    func testCancellingAfterTheChildIsUpStopsIt() async throws {
        let ready = try ReadyFIFO()
        defer { ready.remove() }
        let script = "echo ready > \(ready.shellPath); exec sleep 30"
        let task = Task { try await HostProcess.run(Self.sh, arguments: ["-c", script]) }
        await ready.wait()
        task.cancel()
        let result = try await task.value
        #expect(!result.timedOut)
        #expect(!result.outputTruncated)
        #expect(!result.errorOutputTruncated)
        #expect(result.status == 128 + SIGTERM)
    }

    @Test
    func testCancellingAChildThatIgnoresSIGTERMEndsItWithSIGKILL() async throws {
        let ready = try ReadyFIFO()
        defer { ready.remove() }
        let script = "trap '' TERM; echo ready > \(ready.shellPath); exec sleep 30"
        let task = Task { try await HostProcess.run(Self.sh, arguments: ["-c", script]) }
        await ready.wait()
        task.cancel()
        let result = try await task.value
        #expect(!result.timedOut)
        #expect(result.status == 128 + SIGKILL)
    }

    @Test
    func testASignalDeathReportsTheSignalAndNoTimeout() async throws {
        let blocking = try await shell("kill -TERM $$")
        #expect(blocking.status == 128 + SIGTERM)
        #expect(!blocking.timedOut)
        let async = try await HostProcess.run(Self.sh, arguments: ["-c", "kill -TERM $$"])
        #expect(async.status == 128 + SIGTERM)
        #expect(!async.timedOut)
    }

    @Test
    func testEmptyInputGivesTheChildAnImmediateEndOfFile() async throws {
        let result = try await shell("cat", input: Data())
        #expect(result.status == 0)
        #expect(result.output.isEmpty)
    }

    @Test
    func testAChildThatExitsWithoutReadingLargeInputKeepsItsStatus() async throws {
        let result = try await shell("exit 3", input: Data(repeating: 0x62, count: 1_000_000))
        #expect(result.status == 3)
        #expect(!result.timedOut)
    }

    @Test
    func testBothStreamsOfAMegabyteEachWithInputDoNotDeadlock() async throws {
        let input = Data(repeating: 0x61, count: 1 << 20)
        let result = try await HostProcess.run(
            URL(fileURLWithPath: "/usr/bin/tee"), arguments: ["/dev/stderr"], input: input)
        #expect(result.status == 0)
        #expect(result.output == input)
        #expect(result.errorOutput == input)
    }

    @Test
    func testAnInheritedStreamIsNotCaptured() async throws {
        let result = try await shell("echo inherited", stdout: .inherit)
        #expect(result.status == 0)
        #expect(result.output.isEmpty)
    }

    @Test
    func testRunReturnsTheOutputOfAFinishedChild() async throws {
        let result = try await HostProcess.run(Self.sh, arguments: ["-c", "echo hi"])
        #expect(result.status == 0)
        #expect(String(decoding: result.output, as: UTF8.self) == "hi\n")
    }

    @Test
    func testAMissingExecutableThrows() async {
        await #expect {
            try await HostProcess.run(URL(fileURLWithPath: "/nonexistent/tool"), arguments: [])
        } throws: { error in
            guard case RuntimeFailure.internalError(let message) = error else { return false }
            return message.hasPrefix("cannot run /nonexistent/tool: ")
        }
    }

    private func capture(
        bytes: Int, limit: Int, onStandardError: Bool = false
    ) async throws -> ProcessOutput {
        let redirect = onStandardError ? " >&2" : ""
        return try await HostProcess.run(
            Self.sh, arguments: ["-c", "/usr/bin/head -c \(bytes) /dev/zero\(redirect)"], captureLimit: limit,
            timeout: .seconds(30))
    }

    @Test
    func testTheDefaultCaptureLimitIsEightMebibytes() {
        #expect(HostProcess.defaultCaptureLimit == 8 << 20)
    }

    @Test
    func testOutputOfExactlyTheLimitIsKeptWholeAndNotTruncated() async throws {
        let result = try await capture(bytes: 1024, limit: 1024)
        #expect(result.status == 0)
        #expect(result.output.count == 1024)
        #expect(!result.outputTruncated)
        #expect(!result.errorOutputTruncated)
    }

    @Test
    func testOutputOneByteOverTheLimitIsCutAndFlagged() async throws {
        let result = try await capture(bytes: 1025, limit: 1024)
        #expect(result.status == 0)
        #expect(result.output.count == 1024)
        #expect(result.outputTruncated)
        #expect(!result.errorOutputTruncated)
    }

    @Test
    func testTwentyMebibytesOnStandardOutputKeepTheLimitAndTheChildStillExitsCleanly() async throws {
        let result = try await capture(bytes: 20 << 20, limit: 4096)
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(result.output.count == 4096)
        #expect(result.outputTruncated)
        #expect(!result.errorOutputTruncated)
    }

    @Test
    func testTwentyMebibytesOnStandardErrorKeepTheLimitAndTheChildStillExitsCleanly() async throws {
        let result = try await capture(bytes: 20 << 20, limit: 4096, onStandardError: true)
        #expect(result.status == 0)
        #expect(!result.timedOut)
        #expect(result.errorOutput.count == 4096)
        #expect(result.errorOutputTruncated)
        #expect(!result.outputTruncated)
    }

    @Test
    func testBothStreamsAreCutInTheSameRun() async throws {
        let result = try await HostProcess.run(
            Self.sh, arguments: ["-c", "/usr/bin/head -c 3000 /dev/zero; /usr/bin/head -c 5000 /dev/zero >&2"],
            captureLimit: 1000, timeout: .seconds(30))
        #expect(result.status == 0)
        #expect(result.output.count == 1000)
        #expect(result.errorOutput.count == 1000)
        #expect(result.outputTruncated)
        #expect(result.errorOutputTruncated)
    }

    @Test
    func testOmittingTheLimitUsesTheDefaultOne() async throws {
        let result = try await HostProcess.run(
            Self.sh, arguments: ["-c", "/usr/bin/head -c \(HostProcess.defaultCaptureLimit + 1) /dev/zero"],
            timeout: .seconds(30))
        #expect(result.status == 0)
        #expect(result.output.count == HostProcess.defaultCaptureLimit)
        #expect(result.outputTruncated)
    }

    @Test
    func testALimitOfZeroKeepsNothingAndFlagsOutput() async throws {
        let result = try await capture(bytes: 10, limit: 0)
        #expect(result.output.isEmpty)
        #expect(result.outputTruncated)
        let quiet = try await HostProcess.run(Self.sh, arguments: ["-c", "exit 0"], captureLimit: 0)
        #expect(!quiet.outputTruncated)
        #expect(!quiet.errorOutputTruncated)
    }

    @Test
    func testANegativeLimitBehavesLikeZero() async throws {
        let result = try await capture(bytes: 10, limit: -5, onStandardError: true)
        #expect(result.errorOutput.isEmpty)
        #expect(result.errorOutputTruncated)
        #expect(!result.outputTruncated)
    }

    @Test
    func testASmallLimitStillReportsATimeout() async throws {
        let result = try await HostProcess.run(
            Self.sh, arguments: ["-c", "/usr/bin/head -c 5000 /dev/zero; exec /bin/sleep 30"], captureLimit: 100,
            timeout: .seconds(2))
        #expect(result.timedOut)
        #expect(result.output.count == 100)
        #expect(result.outputTruncated)
    }

    /// A named pipe a child writes to once it is set up; reading it blocks until then.
    private struct ReadyFIFO {
        let url: URL

        init() throws {
            url = FileManager.default.temporaryDirectory.appendingPathComponent("ready-\(UUID().uuidString)")
            guard mkfifo(url.path, 0o600) == 0 else { throw CocoaError(.fileWriteUnknown) }
        }

        var shellPath: String { "'\(url.path)'" }

        func wait() async {
            await withCheckedContinuation { continuation in
                Thread {
                    if let handle = try? FileHandle(forReadingFrom: url) {
                        _ = try? handle.readToEnd()
                        try? handle.close()
                    }
                    continuation.resume()
                }.start()
            }
        }

        func remove() { try? FileManager.default.removeItem(at: url) }
    }
}
