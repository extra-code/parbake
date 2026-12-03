// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import ContainerizationOCI
import Darwin
import Foundation
import Testing

@testable import parbake_agent

struct GuestProcessTests {
    @Test
    func testStdoutReachesTheHostConnection() async throws {
        let ports = HostPorts()
        let process = try guestProcess(["/bin/echo", "hello"], stdout: 2, connect: ports.connect)
        _ = try await process.start()
        #expect(try await process.wait().code == 0)
        #expect(ports.readAll(2) == "hello\n")
    }

    @Test
    func testStderrReachesItsOwnConnection() async throws {
        let ports = HostPorts()
        let process = try guestProcess(["/bin/sh", "-c", "echo out; echo err >&2"], stdout: 2, stderr: 3, connect: ports.connect)
        _ = try await process.start()
        _ = try await process.wait()
        #expect(ports.readAll(2) == "out\n")
        #expect(ports.readAll(3) == "err\n")
    }

    @Test
    func testStdinFromTheHostReachesTheProcess() async throws {
        let ports = HostPorts()
        let process = try guestProcess(["/bin/cat"], stdin: 1, stdout: 2, connect: ports.connect)
        _ = try await process.start()
        ports.send("ping\n", to: 1)
        shutdown(ports.peer(1), SHUT_WR)
        #expect(try await process.wait().code == 0)
        #expect(ports.readAll(2) == "ping\n")
    }

    @Test
    func testCloseStdinEndsCat() async throws {
        let ports = HostPorts()
        let process = try guestProcess(["/bin/cat"], stdin: 1, stdout: 2, connect: ports.connect)
        _ = try await process.start()
        process.closeStdin()
        #expect(try await process.wait().code == 0)
    }

    @Test
    func testWithoutAStdinPortCatSeesEndOfInput() async throws {
        let process = try guestProcess(["/bin/cat"])
        _ = try await process.start()
        #expect(try await process.wait().code == 0)
    }

    @Test
    func testAFailedConnectionFailsTheStart() async throws {
        struct Refused: Error {}
        let process = try guestProcess(["/usr/bin/true"], stdout: 2, connect: { _ in throw Refused() })
        await #expect(throws: Refused.self) { try await process.start() }
        #expect(!process.isRunning)
    }

    @Test
    func testResizeSetsTheTerminalWindowSize() throws {
        let terminal = try PseudoTerminal()
        defer {
            close(terminal.controller)
            close(terminal.device)
        }
        try PseudoTerminal.resize(controller: terminal.controller, columns: 132, rows: 43)
        var size = winsize()
        #expect(ioctl(terminal.device, TIOCGWINSZ, &size) == 0)
        #expect(size.ws_col == 132)
        #expect(size.ws_row == 43)
    }

    @Test
    func testResizeClampsToTheWindowSizeFields() throws {
        let terminal = try PseudoTerminal()
        defer {
            close(terminal.controller)
            close(terminal.device)
        }
        try PseudoTerminal.resize(controller: terminal.controller, columns: 1_000_000, rows: 0)
        var size = winsize()
        #expect(ioctl(terminal.device, TIOCGWINSZ, &size) == 0)
        #expect(size.ws_col == UInt16.max)
        #expect(size.ws_row == 0)
    }

    @Test
    func testResizeWithoutATerminalIsANoOp() async throws {
        let process = try guestProcess(["/usr/bin/true"])
        _ = try await process.start()
        _ = try await process.wait()
        try process.resize(columns: 80, rows: 24)
    }

    @Test
    func testWaitersAreCountedOnlyWhileTheyWait() async throws {
        let process = try guestProcess(["/usr/bin/true"])
        #expect(process.waiterCount == 0)
        _ = try await process.start()
        _ = try await process.wait()
        #expect(process.waiterCount == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func testACancelledWaitThrowsAndLeavesTheProcessRunning() async throws {
        let process = try guestProcess(["/bin/sleep", "30"])
        let pid = try await process.start()
        let before = process.waiterCount
        let waiter = Task { try await process.wait() }
        while process.waiterCount == before {
            try await Task.sleep(for: .milliseconds(5))
        }
        let begin = ContinuousClock.now
        waiter.cancel()
        await #expect(throws: CancellationError.self) { try await waiter.value }
        #expect(ContinuousClock.now - begin < .seconds(1))
        #expect(process.waiterCount == before)
        #expect(process.isRunning)

        let second = Task { try await process.wait() }
        while process.waiterCount == before {
            try await Task.sleep(for: .milliseconds(5))
        }
        try process.signal(SIGKILL)
        #expect(try await second.value.code == 128 + SIGKILL)
        #expect(process.waiterCount == before)
        #expect(kill(pid, 0) != 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func testAlreadyCancelledWaitThrowsWithoutRegistering() async throws {
        let process = try guestProcess(["/bin/sleep", "30"])
        _ = try await process.start()
        defer { try? process.signal(SIGKILL) }
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await process.wait()
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(process.waiterCount == 0)
        #expect(process.isRunning)
        try process.signal(SIGKILL)
        _ = try await process.wait()
    }

    @Test(.timeLimit(.minutes(1)))
    func testConcurrentWaitersAllGetTheExit() async throws {
        let process = try guestProcess(["/bin/sleep", "30"])
        _ = try await process.start()
        let waiters = (0..<3).map { _ in Task { try await process.wait() } }
        while process.waiterCount < 3 {
            try await Task.sleep(for: .milliseconds(5))
        }
        try process.signal(SIGKILL)
        for waiter in waiters {
            #expect(try await waiter.value.code == 128 + SIGKILL)
        }
        #expect(process.waiterCount == 0)
    }

    @Test(.timeLimit(.minutes(3)))
    func testCancellationRacingTheExitNeitherHangsNorResumesTwice() async throws {
        for round in 0..<100 {
            let process = try guestProcess(["/usr/bin/true"])
            _ = try await process.start()
            let waiter = Task { try await process.wait() }
            try await Task.sleep(for: .microseconds(round * 300))
            waiter.cancel()
            do {
                let exit = try await waiter.value
                #expect(exit.code == 0)
            } catch is CancellationError {
            }
            #expect(try await process.wait().code == 0)
            #expect(process.waiterCount == 0)
        }
    }
}

struct LaunchTests {
    private let agent = "/opt/parbake/parbake-agent"
    private let environmentFile = "/var/run/parbake-agent/env/0F0F0F0F"

    @Test
    func testTheSameAccountRunsTheProgramDirectly() async throws {
        let writes = Counter()
        let launch = try await Launch(
            process: hostProcess(["/bin/echo", "a b", "c"]), dependencies: dependencies(currentUID: getuid(), writes: writes))
        #expect(launch.executable == "/bin/echo")
        #expect(launch.arguments == ["/bin/echo", "a b", "c"])
        let account = try Account(user: hostProcess(["x"]).user)
        #expect(launch.environment.contains("USER=\(account.name)"))
        #expect(launch.environment.contains("HOME=\(account.home)"))
        #expect(launch.environmentFile == nil)
        #expect(writes.value == 0)
    }

    @Test
    func testRootStartsAnotherAccountThroughTheAgentReExec() async throws {
        let (process, name) = try otherAccountProcess(["/bin/echo", "a b", "c"], env: ["SECRET=hunter2"])
        let launch = try await Launch(process: process, dependencies: dependencies(currentUID: 0))
        #expect(launch.executable == "/bin/launchctl")
        #expect(
            launch.arguments == [
                "/bin/launchctl", "asuser", String(process.user.uid), "/usr/bin/sudo", "-u", name, "--", agent, "--exec-environment",
                environmentFile, "--", "/bin/echo", "a b", "c",
            ])
        #expect(launch.environmentFile == environmentFile)
        #expect(launch.environment == ["PATH=/usr/bin:/bin:/usr/sbin:/sbin"])
    }

    @Test
    func testNoArgumentCarriesAnEnvironmentEntry() async throws {
        let (process, _) = try otherAccountProcess(
            ["/bin/echo", "x"], env: ["SECRET=hunter2", "SPACED=a b=c d", "EMPTY=", "API_TOKEN=sk-live-0123456789abcdef"])
        let captured = Captured()
        let launch = try await Launch(process: process, dependencies: dependencies(currentUID: 0, captured: captured))
        let written = captured.value
        #expect(written.contains("SECRET=hunter2"))
        #expect(written.contains("SPACED=a b=c d"))
        let values = ["hunter2", "a b=c d", "sk-live-0123456789abcdef"]
        for entry in written {
            let value = String(entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)[1])
            guard !value.isEmpty else { continue }
            for argument in launch.arguments + launch.environment {
                #expect(argument != entry, "an argument is \(entry)")
                #expect(!argument.contains(entry), "an argument carries \(entry)")
            }
        }
        for argument in launch.arguments + launch.environment {
            for value in values {
                #expect(!argument.contains(value), "an argument carries a value")
            }
        }
        #expect(launch.environmentFile != nil)
    }

    @Test
    func testAMissingAgentPathIsAFailedPrecondition() async throws {
        let (process, _) = try otherAccountProcess(["/bin/echo"], env: [])
        let writes = Counter()
        do {
            _ = try await Launch(process: process, dependencies: dependencies(currentUID: 0, agentPath: nil, writes: writes))
            Issue.record("a launch without an agent path succeeded")
        } catch AgentError.failedPrecondition {
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(writes.value == 0)
    }

    @Test
    func testANonRootAgentRefusesAnotherAccount() async throws {
        let (process, _) = try otherAccountProcess(["/bin/echo"], env: [])
        let writes = Counter()
        do {
            _ = try await Launch(process: process, dependencies: dependencies(currentUID: 501, writes: writes))
            Issue.record("a launch for another account succeeded")
        } catch AgentError.failedPrecondition {
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(writes.value == 0)
    }

    @Test
    func testTheEnvironmentFileIsGoneOnceTheProcessEnded() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = "\(directory)/environment"
        let (process, _) = try otherAccountProcess(["/bin/echo"], env: ["SECRET=hunter2"])
        // As a process that is not root, launchctl refuses `asuser` and exits at once.
        let guest = try GuestProcess(
            id: "p", process: process, stdin: nil, stdout: nil, stderr: nil,
            dependencies: writingDependencies(path: path, agentPath: "/nonexistent/parbake-agent"))
        _ = try await guest.start()
        _ = try await guest.wait()
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test
    func testTheEnvironmentFileIsGoneWhenTheSpawnFails() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = "\(directory)/environment"
        var (process, _) = try otherAccountProcess(["/bin/echo"], env: ["SECRET=hunter2"])
        process.cwd = "/nonexistent/working/directory"
        let guest = try GuestProcess(
            id: "p", process: process, stdin: nil, stdout: nil, stderr: nil,
            dependencies: writingDependencies(path: path, agentPath: "/nonexistent/parbake-agent"))
        await #expect(throws: AgentError.self) { try await guest.start() }
        #expect(!guest.isRunning)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test
    func testTheEnvironmentFileIsGoneWhenAConnectionFails() async throws {
        struct Refused: Error {}
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = "\(directory)/environment"
        let (process, _) = try otherAccountProcess(["/bin/echo"], env: ["SECRET=hunter2"])
        let guest = try GuestProcess(
            id: "p", process: process, stdin: nil, stdout: 2, stderr: nil, connect: { _ in throw Refused() },
            dependencies: writingDependencies(path: path, agentPath: "/nonexistent/parbake-agent"))
        await #expect(throws: Refused.self) { try await guest.start() }
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test
    func testRemovingTheEnvironmentFileTouchesOnlyThatPath() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let other = "\(directory)/other"
        FileManager.default.createFile(atPath: other, contents: Data("keep".utf8))
        let (process, _) = try otherAccountProcess(["/bin/echo"], env: [])
        let launch = try await Launch(
            process: process, dependencies: writingDependencies(path: "\(directory)/missing", agentPath: agent))
        launch.removeEnvironmentFile()
        launch.removeEnvironmentFile()
        #expect(FileManager.default.fileExists(atPath: other))
    }

    /// A process of another account than the test's, so the root path is taken; `nobody` exists on every macOS host.
    private func otherAccountProcess(_ args: [String], env: [String]) throws -> (ContainerizationOCI.Process, String) {
        var process = hostProcess(args)
        process.user.username = "nobody"
        process.env = env
        let account = try Account(user: process.user)
        process.user.uid = account.uid
        return (process, account.name)
    }

    private func temporaryDirectory() throws -> String {
        let path = NSTemporaryDirectory() + "parbake-launch-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    private func dependencies(
        currentUID: uid_t, agentPath: String? = "/opt/parbake/parbake-agent", writes: Counter = Counter(), captured: Captured = Captured()
    ) -> Launch.Dependencies {
        let file = environmentFile
        return Launch.Dependencies(
            currentUID: { currentUID },
            requireGUISession: { _, _ in },
            temporaryDirectory: { _ in nil },
            writeEnvironmentFile: { environment, _ in
                writes.increment()
                captured.set(environment)
                return file
            },
            agentPath: { agentPath })
    }

    /// Root dependencies whose environment file is a real file at `path`.
    private func writingDependencies(path: String, agentPath: String) -> Launch.Dependencies {
        Launch.Dependencies(
            currentUID: { 0 },
            requireGUISession: { _, _ in },
            temporaryDirectory: { _ in nil },
            writeEnvironmentFile: { (environment, _) throws(AgentError) in
                guard FileManager.default.createFile(atPath: path, contents: Data(environment.joined(separator: "\n").utf8)) else {
                    throw AgentError.posix("create \(path)", errno)
                }
                return path
            },
            agentPath: { agentPath })
    }
}

/// `@unchecked Sendable`: `lock` guards `count`.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

/// `@unchecked Sendable`: `lock` guards `environment`.
private final class Captured: @unchecked Sendable {
    private let lock = NSLock()
    private var environment: [String] = []
    var value: [String] { lock.withLock { environment } }
    func set(_ environment: [String]) { lock.withLock { self.environment = environment } }
}
