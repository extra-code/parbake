// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

@testable import parbake_agent

struct AgentExitTests {
    struct Row: Sendable {
        let error: any Error
        let listening: Bool
        let code: Int32
    }

    static let rows: [Row] = [
        Row(error: AgentError.usage("x"), listening: false, code: 64),
        Row(error: AgentError.usage("x"), listening: true, code: 64),
        Row(error: AgentError.posix("listen", EADDRINUSE), listening: false, code: 69),
        Row(error: AgentError.invalidArgument("x"), listening: false, code: 69),
        Row(error: AgentError.posix("accept", EIO), listening: true, code: 70),
        Row(error: CancellationError(), listening: true, code: 70),
        Row(error: CancellationError(), listening: false, code: 69),
    ]

    @Test(arguments: rows)
    func testTheExitCode(row: Row) {
        #expect(AgentExit.code(for: row.error, listening: row.listening) == row.code)
    }

    struct MessageRow: Sendable {
        let error: any Error
        let contains: String
    }

    static let messageRows: [MessageRow] = [
        MessageRow(error: AgentError.posix("listen on vsock port 1024", EADDRINUSE), contains: "Address already in use"),
        MessageRow(error: AgentError.posix("listen on vsock port 1024", EADDRINUSE), contains: "listen on vsock port 1024 failed: "),
        MessageRow(error: AgentError.usage("the port is bad"), contains: "the port is bad"),
        MessageRow(error: AgentError.invalidArgument("bad value"), contains: "bad value"),
        MessageRow(error: CancellationError(), contains: "CancellationError"),
    ]

    @Test(arguments: messageRows)
    func testTheLogTextIsReadable(row: MessageRow) {
        let text = AgentExit.message(for: row.error)
        #expect(text.contains(row.contains))
        #expect(!text.contains("posix("))
        #expect(!text.contains("usage("))
        #expect(!text.contains("invalidArgument("))
    }

    @Test(arguments: ["-5", "abc", "4294967295"])
    func testTheBuiltAgentRejectsABadPortWithUsage(argument: String) throws {
        let binary = try BuiltAgent.url()
        let process = Process()
        process.executableURL = binary
        process.arguments = [argument]
        let err = Pipe()
        process.standardError = err
        try process.run()
        let errors = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        #expect(process.terminationStatus == 64)
        #expect(errors.hasPrefix("parbake-agent: "))
        #expect(errors.contains("usage: parbake-agent [port]"))
    }
}
