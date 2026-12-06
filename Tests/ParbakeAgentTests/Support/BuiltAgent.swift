// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Testing

/// The built `parbake-agent` executable, run as a child process.
///
/// The process tests run the built product, which `swift build --product parbake-agent` builds.
/// The environment variable `PARBAKE_AGENT_BINARY` names another executable.
enum BuiltAgent {
    struct Result {
        let status: Int32
        let reason: Process.TerminationReason
        let output: String
        let errors: String
    }

    /// The executable named by `PARBAKE_AGENT_BINARY`, else the debug build; fails the test when it is missing.
    static func url() throws -> URL {
        if let override = ProcessInfo.processInfo.environment["PARBAKE_AGENT_BINARY"], !override.isEmpty {
            let binary = URL(fileURLWithPath: override)
            try #require(
                FileManager.default.isExecutableFile(atPath: binary.path), "\(binary.path) from PARBAKE_AGENT_BINARY is not executable")
            return binary
        }
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let binary = root.appendingPathComponent(".build/debug/parbake-agent")
        try #require(
            FileManager.default.isExecutableFile(atPath: binary.path),
            "\(binary.path) is missing: run `swift build --product parbake-agent` first")
        return binary
    }

    static func run(_ arguments: [String]) throws -> Result {
        let process = Process()
        process.executableURL = try url()
        process.arguments = arguments
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        try process.run()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let errors = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Result(
            status: process.terminationStatus,
            reason: process.terminationReason,
            output: String(decoding: output, as: UTF8.self),
            errors: String(decoding: errors, as: UTF8.self))
    }
}
