// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Dispatch
import Synchronization
import vmnet

@testable import RuntimeMacOS

/// A stand-in for the vmnet calls of `GuestDHCPServer` that records every call.
final class FakeDHCPInterface: Sendable {
    private final class Token: Sendable {}

    private static let token = Token()

    /// The reference the fake's start call returns; it points at an object the fake never reads.
    static var reference: interface_ref { interface_ref(Unmanaged.passUnretained(token).toOpaque()) }

    private struct State {
        var answer: GuestDHCPServer.Interface.StartAnswer?
        var returnsReference = true
        var eventStatus = vmnet_return_t.VMNET_SUCCESS
        var completion: (@Sendable (GuestDHCPServer.Interface.StartAnswer) -> Void)?
        var starts = 0
        var eventCallbacks = 0
        var stops = 0
    }

    private let state = Mutex(State())

    /// Delivers `answer` from the start call; without one the completion is held for `complete`.
    init(
        answer: GuestDHCPServer.Interface.StartAnswer? = nil, returnsReference: Bool = true, eventStatus: vmnet_return_t = .VMNET_SUCCESS
    ) {
        state.withLock {
            $0.answer = answer
            $0.returnsReference = returnsReference
            $0.eventStatus = eventStatus
        }
    }

    static func answer(
        status: vmnet_return_t = .VMNET_SUCCESS, mac: [UInt8] = [0x02, 0, 0, 0, 0, 1], packetSize: Int = 1600
    ) -> GuestDHCPServer.Interface.StartAnswer {
        .init(status: status, mac: mac, packetSize: packetSize)
    }

    var starts: Int { state.withLock { $0.starts } }
    var eventCallbacks: Int { state.withLock { $0.eventCallbacks } }
    var stops: Int { state.withLock { $0.stops } }
    /// True once the start call ran and its completion is held.
    var isWaitingForCompletion: Bool { state.withLock { $0.completion != nil } }

    /// Delivers `answer` to the held start completion.
    func complete(with answer: GuestDHCPServer.Interface.StartAnswer) {
        let completion = state.withLock { $0.completion }
        completion?(answer)
    }

    var interface: GuestDHCPServer.Interface {
        GuestDHCPServer.Interface(
            start: { _, _, completion in
                let (answer, returnsReference) = self.state.withLock { state -> (GuestDHCPServer.Interface.StartAnswer?, Bool) in
                    state.starts += 1
                    if state.answer == nil {
                        state.completion = completion
                    }
                    return (state.answer, state.returnsReference)
                }
                if let answer {
                    completion(answer)
                }
                return returnsReference ? Self.reference : nil
            },
            setEventCallback: { _, _, handler in
                self.state.withLock {
                    if handler != nil {
                        $0.eventCallbacks += 1
                    }
                    return $0.eventStatus
                }
            },
            stop: { _, queue, completion in
                self.state.withLock { $0.stops += 1 }
                queue.async { completion(.VMNET_SUCCESS) }
            }
        )
    }
}
