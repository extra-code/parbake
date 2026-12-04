// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import ContainerizationOCI
import Foundation
import Testing

@testable import parbake_agent

struct TemporaryDirectoriesTests {
    private func account() throws -> Account {
        try Account(user: ContainerizationOCI.User(username: "root"))
    }

    @Test
    func testAnAbsolutePathFromAFinishedGetconfIsTheDirectory() async throws {
        let path = await TemporaryDirectories.directory(
            ofOther: try account(), capture: { _, _ in (0, "/var/folders/ab/T/\n", false) })
        #expect(path == "/var/folders/ab/T/")
    }

    @Test
    func testATruncatedGetconfResultYieldsNoDirectory() async throws {
        let path = await TemporaryDirectories.directory(
            ofOther: try account(), capture: { _, _ in (0, "/var/folders/ab/T/", true) })
        #expect(path == nil)
    }

    @Test(arguments: [(Int32(1), "/var/folders/ab/T/"), (0, "relative/T/"), (0, "")])
    func testAFailedOrNonAbsoluteGetconfResultYieldsNoDirectory(status: Int32, output: String) async throws {
        let path = await TemporaryDirectories.directory(ofOther: try account(), capture: { _, _ in (status, output, false) })
        #expect(path == nil)
    }

    @Test
    func testAGetconfThatCouldNotRunYieldsNoDirectory() async throws {
        #expect(await TemporaryDirectories.directory(ofOther: try account(), capture: { _, _ in nil }) == nil)
    }
}
