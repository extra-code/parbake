// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
import GRPCCore
import GRPCNIOTransportHTTP2
import NIOPosix
import ParbakeVersion

@main
struct ParbakeAgent {
    static func main() async {
        // The re-exec modes run before any signal disposition changes, so an ignored SIGPIPE never reaches a job.
        ControllingTerminal.runIfRequested(CommandLine.arguments)
        EnvironmentFile.runIfRequested(CommandLine.arguments)

        signal(SIGPIPE, SIG_IGN)
        var listening = false
        do {
            let arguments = try AgentArguments.parse(Array(CommandLine.arguments.dropFirst()))
            try await serve(port: arguments.port, listening: &listening)
        } catch {
            if case AgentError.usage(let message) = error {
                log(message)
                FileHandle.standardError.write(Data("\(AgentArguments.usage)\n".utf8))
            } else if listening {
                log(AgentExit.message(for: error))
            } else {
                log("cannot start: \(AgentExit.message(for: error))")
            }
            exit(AgentExit.code(for: error, listening: listening))
        }
    }

    private static func serve(port: UInt32, listening: inout Bool) async throws {
        // The gRPC server listens only on a Unix socket that no other account can open; the host reaches it
        // through VsockFront, which admits the host's CID alone.
        let socketPath =
            getuid() == 0
            ? "/var/run/parbake-agent.sock"
            : FileManager.default.temporaryDirectory.appendingPathComponent("parbake-agent-\(port).sock").path

        // The vsock port is bound before the socket path is unlinked, so a second agent on the same port
        // never removes the socket of the running one. The front connects to the socket per connection.
        let front = try VsockFront(port: port, backend: socketPath)
        unlink(socketPath)
        // Only the agent that owns the port sweeps, so a second agent never deletes the running one's files.
        if getuid() == 0 {
            EnvironmentFile.sweep()
        }
        umask(0o077)

        let server = GRPCServer(
            transport: .http2NIOPosix(
                address: .unixDomainSocket(path: socketPath),
                transportSecurity: .plaintext,
                eventLoopGroup: MultiThreadedEventLoopGroup.singleton
            ),
            services: [SandboxService()]
        )
        front.start()
        setenv(AgentVersionLine.variable, AgentVersionLine.current.description, 1)
        try await withThrowingDiscardingTaskGroup { group in
            group.addTask { try await server.serve() }
            // The socket is created under umask 077; once it is bound, processes the agent starts get the
            // umask of a login session, else every file a job writes is readable by its owner alone.
            _ = try await server.listeningAddress
            umask(0o022)
            listening = true
            log("serving SandboxContext on vsock port \(port) for the host, through \(socketPath)")
        }
    }
}
