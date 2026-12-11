// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import GRPCCore

/// The exit status and the log text of the agent for a failure.
enum AgentExit {
    /// 64 for a usage error, 69 for any other error before the server listens, 70 after it listened.
    static func code(for error: any Error, listening: Bool) -> Int32 {
        if case AgentError.usage = error {
            return 64
        }
        return listening ? 70 : 69
    }

    /// The text the agent logs for `error`: the message of the RPC status for an `AgentError`, else the error's description.
    static func message(for error: any Error) -> String {
        if let error = error as? AgentError {
            return error.rpcError.message
        }
        return String(describing: error)
    }
}
