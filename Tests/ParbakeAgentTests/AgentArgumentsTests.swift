// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Testing

@testable import parbake_agent

struct AgentArgumentsTests {
    @Test
    func testNoArgumentGivesPort1024() throws {
        let arguments = try AgentArguments.parse([])
        #expect(arguments.port == 1024)
    }

    @Test(arguments: [("1", UInt32(1)), ("1024", 1024), ("007", 7), ("4294967294", UInt32.max - 1), ("0000000000000000042", 42)])
    func testADigitsOnlyArgumentIsThePort(text: String, port: UInt32) throws {
        let arguments = try AgentArguments.parse([text])
        #expect(arguments.port == port)
    }

    @Test(arguments: ["+5", "-5", "abc", "0", "000", "4294967295", "4294967296", "99999999999999999999", "", "12a", " 5", "5 ", "٣"])
    func testAnythingElseIsAUsageError(text: String) {
        do {
            _ = try AgentArguments.parse([text])
            Issue.record("\(text) was accepted")
        } catch AgentError.usage(let message) {
            #expect(message.contains("port"))
            #expect(message.contains("4294967294"))
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }

    @Test
    func testASecondArgumentIsAUsageError() {
        do {
            _ = try AgentArguments.parse(["1024", "1025"])
            Issue.record("two arguments were accepted")
        } catch AgentError.usage {
        } catch {
            Issue.record("unexpected error \(error)")
        }
    }
}
