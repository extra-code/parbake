// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

/// The command line of the agent.
struct AgentArguments {
    /// The vsock port the agent serves on.
    let port: UInt32

    /// The highest port the agent binds; 4294967295 is `VMADDR_PORT_ANY`, which binds an arbitrary port.
    static let maxPort: UInt32 = 4_294_967_294

    /// Parses the arguments after the program name: none, or one port from 1 to 4294967294.
    /// Throws `AgentError.usage` for anything else.
    static func parse(_ arguments: [String]) throws(AgentError) -> AgentArguments {
        guard arguments.count <= 1 else {
            throw AgentError.usage("expected at most one argument, the vsock port from 1 to 4294967294; got \(arguments.count)")
        }
        guard let text = arguments.first else {
            return AgentArguments(port: 1024)
        }
        let isDigits = !text.isEmpty && text.utf8.allSatisfy { (0x30...0x39).contains($0) }
        guard isDigits, let value = UInt32(text, radix: 10), (1...maxPort).contains(value) else {
            throw AgentError.usage("the port \"\(text)\" is not a number from 1 to 4294967294")
        }
        return AgentArguments(port: value)
    }
}

extension AgentArguments {
    /// The usage line printed after a usage error.
    static let usage = "usage: parbake-agent [port]"
}
