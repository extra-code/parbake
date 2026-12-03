// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Darwin
import Foundation
import Testing

@testable import parbake_agent

struct EnvironmentFileTests {
    @Test
    func testEntriesRoundTripInOrder() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let entries = ["A=1", "MULTI=line one\nline two", "EQ=a=b=c", "SPACES=a b  c ", "EMPTY=", "LAST=z"]
        let path = try write(entries, in: directory)
        let read = try EnvironmentFile.read(path)
        #expect(read == entries)
    }

    @Test
    func testAnEmptyEnvironmentRoundTrips() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write([], in: directory)
        #expect(try EnvironmentFile.read(path).isEmpty)
    }

    @Test
    func testAnEntryWithoutAnEqualsSignRoundTrips() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["NOVALUE"], in: directory)
        #expect(try EnvironmentFile.read(path) == ["NOVALUE"])
    }

    @Test
    func testTheFileHasModeZeroFourHundredAndTheRequestedOwner() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["A=1"], in: directory)
        #expect(path.hasPrefix(directory + "/"))
        #expect(try mode(of: path) == 0o400)
        var status = stat()
        #expect(lstat(path, &status) == 0)
        #expect(status.st_uid == getuid())
        #expect(status.st_gid == getgid())
    }

    @Test
    func testTheDirectoryIsCreatedWithModeOneSevenThreeThree() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let directory = parent + "/env"
        _ = try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: parent, components: ["env"])
        #expect(try mode(of: directory) == 0o1733)
    }

    @Test
    func testIntermediateDirectoriesAreCreated() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let directory = parent + "/a/b/env"
        let path = try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: parent, components: ["a", "b", "env"])
        #expect(path.hasPrefix(directory + "/"))
        #expect(try EnvironmentFile.read(path) == ["A=1"])
        #expect(try mode(of: directory) == 0o1733)
        #expect(try mode(of: parent + "/a") == 0o755)
        #expect(try mode(of: parent + "/a/b") == 0o755)
    }

    @Test
    func testAnExistingDirectoryOwnedByTheUserIsAcceptedAndReModed() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        try FileManager.default.createDirectory(atPath: parent + "/env", withIntermediateDirectories: false)
        #expect(chmod(parent + "/env", 0o755) == 0)
        let path = try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: parent, components: ["env"])
        #expect(try EnvironmentFile.read(path) == ["A=1"])
        #expect(try mode(of: parent + "/env") == 0o1733)
    }

    @Test
    func testASymbolicLinkAtTheFinalComponentIsRefusedAndItsTargetUntouched() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let target = parent + "/target"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: false)
        #expect(chmod(target, 0o700) == 0)
        #expect(symlink(target, parent + "/env") == 0)
        #expect {
            try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: parent, components: ["env"])
        } throws: { error in
            if case AgentError.failedPrecondition(let message) = error { message.contains(parent + "/env") } else { false }
        }
        #expect(try mode(of: target) == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target).isEmpty)
    }

    @Test
    func testASymbolicLinkAtTheParentComponentIsRefusedWithoutCreatingBelowIt() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let target = parent + "/target"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: false)
        #expect(symlink(target, parent + "/outer") == 0)
        #expect {
            try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: parent, components: ["outer", "env"])
        } throws: { error in
            if case AgentError.failedPrecondition(let message) = error { message.contains(parent + "/outer") } else { false }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: target).isEmpty)
    }

    @Test
    func testARegularFileAtAComponentIsRefused() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        #expect(FileManager.default.createFile(atPath: parent + "/env", contents: Data()))
        #expect {
            try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: parent, components: ["env"])
        } throws: { error in
            if case AgentError.failedPrecondition = error { true } else { false }
        }
        var status = stat()
        #expect(lstat(parent + "/env", &status) == 0)
        #expect(status.st_mode & S_IFMT == S_IFREG)
    }

    @Test(.disabled("a directory owned by another account needs root to create"))
    func testADirectoryOwnedBySomeoneElseIsRefused() {}

    @Test
    func testAnExistingDirectoryWithAnotherModeGetsModeOneSevenThreeThree() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        #expect(chmod(directory, 0o755) == 0)
        _ = try write(["A=1"], in: directory)
        #expect(try mode(of: directory) == 0o1733)
    }

    @Test
    func testTwoWritesCreateTwoFiles() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let first = try write(["A=1"], in: directory)
        let second = try write(["A=2"], in: directory)
        #expect(first != second)
        #expect(try EnvironmentFile.read(first) == ["A=1"])
        #expect(try EnvironmentFile.read(second) == ["A=2"])
    }

    @Test
    func testAnEntryWithANulByteIsRefused() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        #expect {
            try write(["A=1\0B=2"], in: directory)
        } throws: { error in
            if case AgentError.invalidArgument = error { true } else { false }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
    }

    @Test(arguments: ["=value", "", "="])
    func testAnEntryWithAnEmptyKeyIsRefused(entry: String) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        #expect {
            try write(["A=1", entry], in: directory)
        } throws: { error in
            if case AgentError.invalidArgument = error { true } else { false }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
    }

    @Test
    func testARefusedEntryCreatesNoDirectory() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        #expect(throws: AgentError.self) {
            try write(["=value"], in: parent + "/env")
        }
        #expect(!FileManager.default.fileExists(atPath: parent + "/env"))
    }

    @Test
    func testReadRefusesASymbolicLink() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let target = directory + "/target"
        #expect(FileManager.default.createFile(atPath: target, contents: Data("A=1\0".utf8)))
        let link = directory + "/link"
        #expect(symlink(target, link) == 0)
        #expect(throws: AgentError.self) {
            try EnvironmentFile.read(link)
        }
    }

    @Test
    func testReadRefusesADirectory() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        #expect(throws: AgentError.self) {
            try EnvironmentFile.read(directory)
        }
    }

    @Test(.disabled("a file owned by another account needs root to create"))
    func testReadRefusesAFileOwnedBySomeoneElse() {}

    @Test
    func testReadRefusesUnterminatedContent() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/file"
        #expect(FileManager.default.createFile(atPath: path, contents: Data("A=1\0B=2".utf8)))
        #expect {
            try EnvironmentFile.read(path)
        } throws: { error in
            if case AgentError.invalidArgument = error { true } else { false }
        }
    }

    @Test
    func testReadRefusesInvalidUTF8() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/file"
        #expect(FileManager.default.createFile(atPath: path, contents: Data([0x41, 0x3D, 0xFF, 0x00])))
        #expect {
            try EnvironmentFile.read(path)
        } throws: { error in
            if case AgentError.invalidArgument = error { true } else { false }
        }
    }

    @Test
    func testReadAcceptsAFileOfExactlyTheLimit() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/file"
        let entry = "A=" + String(repeating: "x", count: EnvironmentFile.sizeLimit - 3)
        #expect(FileManager.default.createFile(atPath: path, contents: Data((entry + "\0").utf8)))
        #expect(try EnvironmentFile.read(path) == [entry])
    }

    @Test
    func testReadRefusesAFileOneByteOverTheLimit() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/file"
        let entry = "A=" + String(repeating: "x", count: EnvironmentFile.sizeLimit - 2)
        #expect(FileManager.default.createFile(atPath: path, contents: Data((entry + "\0").utf8)))
        do {
            _ = try EnvironmentFile.read(path)
            Issue.record("a file over the limit was read")
        } catch AgentError.invalidArgument(let message) {
            #expect(message.contains(path))
            #expect(message.contains("\(EnvironmentFile.sizeLimit)"))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test
    func testWriteAcceptsAnEnvironmentOfExactlyTheLimitAndReadsItBack() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let entry = "A=" + String(repeating: "x", count: EnvironmentFile.sizeLimit - 3)
        let path = try write([entry], in: directory)
        #expect(try EnvironmentFile.read(path) == [entry])
    }

    @Test
    func testWriteRefusesAnOversizedEnvironmentAndCreatesNothing() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let entry = "A=" + String(repeating: "x", count: EnvironmentFile.sizeLimit - 2)
        do {
            _ = try write([entry], in: parent + "/env")
            Issue.record("an oversized environment was written")
        } catch AgentError.invalidArgument(let message) {
            #expect(message.contains("\(EnvironmentFile.sizeLimit)"))
        } catch {
            Issue.record("unexpected error \(error)")
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent).isEmpty)
    }

    @Test
    func testWriteWithAMissingBaseThrowsAndCreatesNothing() {
        let base = NSTemporaryDirectory() + "parbake-agent-missing-" + UUID().uuidString
        #expect(throws: AgentError.self) {
            try EnvironmentFile.write(["A=1"], owner: getuid(), group: getgid(), base: base, components: ["env"])
        }
        #expect(!FileManager.default.fileExists(atPath: base))
    }

    @Test
    func testReadOfAMissingFileFails() throws {
        #expect(throws: AgentError.self) {
            try EnvironmentFile.read("/nonexistent/parbake-agent-test")
        }
    }

    @Test
    func testReadOfAnEmptyFileIsEmpty() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/file"
        #expect(FileManager.default.createFile(atPath: path, contents: Data()))
        #expect(try EnvironmentFile.read(path).isEmpty)
    }

    @Test
    func testSweepRemovesEveryFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        for name in ["one", "two", "three"] {
            #expect(FileManager.default.createFile(atPath: directory + "/" + name, contents: Data("A=1\0".utf8)))
        }
        sweep(directory)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
    }

    @Test
    func testSweepLeavesASubdirectoryAndASymbolicLinkTargetAlone() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let outside = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: outside) }
        let kept = outside + "/kept"
        #expect(FileManager.default.createFile(atPath: kept, contents: Data("A=1\0".utf8)))
        let nested = directory + "/sub"
        try FileManager.default.createDirectory(atPath: nested, withIntermediateDirectories: false)
        #expect(FileManager.default.createFile(atPath: nested + "/inner", contents: Data()))
        #expect(symlink(outside, directory + "/linked") == 0)
        #expect(symlink(kept, directory + "/link") == 0)
        #expect(FileManager.default.createFile(atPath: directory + "/plain", contents: Data()))

        sweep(directory)

        #expect(!FileManager.default.fileExists(atPath: directory + "/plain"))
        #expect(FileManager.default.fileExists(atPath: nested + "/inner"))
        #expect(FileManager.default.fileExists(atPath: kept))
        #expect(FileManager.default.fileExists(atPath: outside))
    }

    @Test
    func testSweepOfAMissingDirectoryIsANoOp() {
        EnvironmentFile.sweep(base: "/nonexistent", components: ["parbake-agent-test"])
    }

    @Test
    func testSweepWithAMissingBaseDoesNothing() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let base = parent + "/absent"
        EnvironmentFile.sweep(base: base, components: ["env"])
        #expect(!FileManager.default.fileExists(atPath: base))
        #expect(try FileManager.default.contentsOfDirectory(atPath: parent).isEmpty)
    }

    @Test
    func testSweepOfASymbolicLinkedDirectoryRemovesNothingInTheTarget() throws {
        let parent = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: parent) }
        let target = parent + "/target"
        try FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: false)
        #expect(FileManager.default.createFile(atPath: target + "/kept", contents: Data()))
        #expect(symlink(target, parent + "/env") == 0)
        EnvironmentFile.sweep(base: parent, components: ["env"])
        #expect(FileManager.default.fileExists(atPath: target + "/kept"))
    }

    @Test
    func testRunIfRequestedReturnsForOtherArguments() {
        EnvironmentFile.runIfRequested(["parbake-agent"])
        EnvironmentFile.runIfRequested(["parbake-agent", "7000"])
        EnvironmentFile.runIfRequested(["parbake-agent", "--controlling-terminal", "/bin/sh"])
    }

    @Test
    func testTheModeExecutesWithExactlyTheEntriesAsEnvironment() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let entries = ["ALPHA=1", "BETA=two words", "GAMMA=a=b", "EMPTY="]
        let path = try write(entries, in: directory)
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--", "/usr/bin/env"])
        #expect(result.status == 0)
        let lines = result.output.split(separator: "\n").map(String.init)
        #expect(lines.count == entries.count)
        #expect(Set(lines) == Set(entries))
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test
    func testTheModePassesTheArgumentsAfterTheExecutable() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["A=1"], in: directory)
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--", "/bin/sh", "-c", "echo \"$0 $1 $A\"", "zero", "one"])
        #expect(result.status == 0)
        #expect(result.output == "zero one 1\n")
    }

    @Test
    func testTheModeLeavesSIGPIPEAtItsDefault() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["A=1"], in: directory)
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--", "/bin/sh", "-c", "kill -PIPE $$; echo alive"])
        #expect(result.reason == .uncaughtSignal)
        #expect(result.status == SIGPIPE)
        #expect(!result.output.contains("alive"))
    }

    @Test
    func testTheModeWithoutTheSeparatorExits127() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["A=1"], in: directory)
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "/usr/bin/env"])
        #expect(result.status == 127)
        #expect(result.errors.hasPrefix("parbake-agent: "))
        #expect(result.errors.contains("--"))
    }

    @Test
    func testTheModeWithoutAnExecutableExits127() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["A=1"], in: directory)
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--"])
        #expect(result.status == 127)
        #expect(result.errors.hasPrefix("parbake-agent: "))
        #expect(result.errors.contains("executable"))
    }

    @Test
    func testTheModeWithAMissingFileExits127() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "/absent"
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--", "/usr/bin/env"])
        #expect(result.status == 127)
        #expect(result.errors.hasPrefix("parbake-agent: "))
        #expect(result.errors.contains(path))
        #expect(result.output.isEmpty)
    }

    @Test(.enabled(if: getuid() != 0, "root can unlink inside a directory without write permission"))
    func testTheModeExecutesNothingAndExits127WhenTheFileCannotBeUnlinked() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let locked = directory + "/locked"
        try FileManager.default.createDirectory(atPath: locked, withIntermediateDirectories: false)
        let path = locked + "/env"
        #expect(FileManager.default.createFile(atPath: path, contents: Data("A=1\0".utf8)))
        let marker = directory + "/marker"
        #expect(chmod(locked, 0o500) == 0)
        defer { _ = chmod(locked, 0o700) }
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--", "/usr/bin/touch", marker])
        #expect(result.status == 127)
        #expect(result.errors.hasPrefix("parbake-agent: unlink "))
        #expect(!FileManager.default.fileExists(atPath: marker))
        #expect(FileManager.default.fileExists(atPath: path))
    }

    @Test
    func testTheModeWithAMissingExecutableExits127AfterRemovingTheFile() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let path = try write(["A=1"], in: directory)
        let result = try BuiltAgent.run([EnvironmentFile.flag, path, "--", directory + "/no-such-program"])
        #expect(result.status == 127)
        #expect(result.errors.hasPrefix("parbake-agent: "))
        #expect(result.errors.contains("no-such-program"))
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    private func temporaryDirectory() throws -> String {
        let path = NSTemporaryDirectory() + "parbake-agent-env-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)
        return path
    }

    private func write(_ entries: [String], in directory: String) throws -> String {
        let url = URL(fileURLWithPath: directory)
        return try EnvironmentFile.write(
            entries, owner: getuid(), group: getgid(),
            base: url.deletingLastPathComponent().path, components: [url.lastPathComponent])
    }

    private func sweep(_ directory: String) {
        let url = URL(fileURLWithPath: directory)
        EnvironmentFile.sweep(base: url.deletingLastPathComponent().path, components: [url.lastPathComponent])
    }

    private func mode(of path: String) throws -> mode_t {
        var status = stat()
        #expect(lstat(path, &status) == 0)
        return status.st_mode & 0o7777
    }
}
