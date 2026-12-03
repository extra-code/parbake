// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Dispatch
import Testing
import vmnet

@testable import RuntimeMacOS

/// The server's frame handling and its start-callback parse, without a vmnet interface.
struct GuestDHCPServerTests {
    private static let guest: [UInt8] = [0xfe, 0x28, 0x22, 0x08, 0x0e, 0x4d]
    private static let server: [UInt8] = [0x02, 0x00, 0x00, 0x00, 0x00, 0x01]
    private static let lease = DHCPMessage.Lease(
        clientMAC: guest, address: [192, 168, 64, 2], subnetMask: [255, 255, 255, 0], gateway: [192, 168, 64, 1], nameservers: [[192, 168, 64, 1]])

    /// A client frame from `mac` with `options` after the magic cookie.
    private static func frame(mac: [UInt8] = guest, options: [UInt8]) -> [UInt8] {
        var bootp = [UInt8](repeating: 0, count: 236)
        bootp[0] = 1
        bootp[1] = 1
        bootp[2] = 6
        bootp.replaceSubrange(4..<8, with: [0xde, 0xad, 0xbe, 0xef])
        bootp.replaceSubrange(28..<34, with: mac)
        let payload = bootp + DHCPMessage.magicCookie + options
        let udpLength = 8 + payload.count
        let udp: [UInt8] = [0, 68, 0, 67, UInt8(udpLength >> 8), UInt8(udpLength & 0xff), 0, 0] + payload
        let ipLength = 20 + udp.count
        let ip: [UInt8] = [
            0x45, 0, UInt8(ipLength >> 8), UInt8(ipLength & 0xff), 0, 0, 0, 0, 64, 17, 0, 0, 0, 0, 0, 0, 255, 255, 255, 255,
        ]
        return [UInt8](repeating: 0xff, count: 6) + mac + [0x08, 0x00] + ip + udp
    }

    @Test
    func aDiscoverIsOffered() throws {
        let answer = try #require(Self.respond(Self.frame(options: [53, 1, 1, 255])))
        #expect(answer.request == .discover)
        #expect(answer.replyKind == .offer)
        #expect(answer.reply.starts(with: [UInt8](repeating: 0xff, count: 6) + Self.server + [0x08, 0x00]))
        #expect(answer.reply.suffix(from: DHCPMessage.bootpOffset + 16).starts(with: Self.lease.address))
    }

    @Test
    func aRequestForTheLeasedAddressIsAcknowledged() throws {
        let answer = try #require(Self.respond(Self.frame(options: [53, 1, 3, 50, 4, 192, 168, 64, 2, 255])))
        #expect(answer.request == .request)
        #expect(answer.replyKind == .ack)
    }

    @Test
    func aForeignClientGetsNoReply() {
        let foreign = Self.frame(mac: [0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff], options: [53, 1, 1, 255])
        #expect(Self.respond(foreign) == nil)
    }

    @Test
    func aMalformedFrameGetsNoReply() {
        #expect(Self.respond([]) == nil)
        #expect(Self.respond(Array(Self.frame(options: [53, 1, 1, 255]).prefix(40))) == nil)
        #expect(Self.respond(Self.frame(options: [255])) == nil)
    }

    @Test
    func startParametersCarryTheMACAndPacketSize() {
        let settings = GuestDHCPServer.interfaceSettings(macAddress: "fe:28:22:08:0e:4d", maxPacketSize: 1600, defaultPacketSize: 1518)
        #expect(settings.mac == Self.guest)
        #expect(settings.packetSize == 1600)
    }

    @Test
    func startParametersFallBackToTheDefaults() {
        let missing = GuestDHCPServer.interfaceSettings(macAddress: nil, maxPacketSize: 0, defaultPacketSize: 1518)
        #expect(missing.mac == nil)
        #expect(missing.packetSize == 1518)
        #expect(GuestDHCPServer.interfaceSettings(macAddress: "nonsense", maxPacketSize: 0, defaultPacketSize: 1518).mac == [])
    }

    private func server(_ fake: FakeDHCPInterface, timeout: Duration = .seconds(10)) -> GuestDHCPServer {
        GuestDHCPServer(lease: Self.lease, interface: fake.interface, startTimeout: timeout)
    }

    /// Returns once every block queued on the server's queue before the call has run; `stop` is a barrier on that queue.
    private func drain(_ server: GuestDHCPServer) async {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                server.stop()
                continuation.resume()
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func aSuccessfulStartSetsTheEventCallbackAndStopsNothing() async throws {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer())
        let server = server(fake)
        try await server.start(on: Self.network)
        #expect(fake.starts == 1)
        #expect(fake.eventCallbacks == 1)
        #expect(fake.stops == 0)
        await drain(server)
        #expect(fake.stops == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aFailureStatusFailsTheStartAndStopsTheInterfaceOnce() async {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer(status: .VMNET_INVALID_ARGUMENT))
        let server = server(fake)
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_INVALID_ARGUMENT)) {
            try await server.start(on: Self.network)
        }
        await drain(server)
        #expect(fake.stops == 1)
        #expect(fake.eventCallbacks == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func aMissingMACAddressFailsTheStartAndStopsTheInterfaceOnce() async {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer(mac: [1, 2, 3]))
        let server = server(fake)
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_SUCCESS)) {
            try await server.start(on: Self.network)
        }
        await drain(server)
        #expect(fake.stops == 1)
        #expect(fake.eventCallbacks == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func noAnswerFailsTheStartAfterTheTimeoutAndStopsTheInterfaceOnce() async {
        let fake = FakeDHCPInterface()
        let server = server(fake, timeout: .milliseconds(50))
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_FAILURE)) {
            try await server.start(on: Self.network)
        }
        await drain(server)
        #expect(fake.stops == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aCompletionAfterTheTimeoutStoresNothingAndAddsNoStop() async {
        let fake = FakeDHCPInterface()
        let server = server(fake, timeout: .milliseconds(50))
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_FAILURE)) {
            try await server.start(on: Self.network)
        }
        fake.complete(with: FakeDHCPInterface.answer())
        await drain(server)
        await drain(server)
        #expect(fake.stops == 1)
        #expect(fake.eventCallbacks == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellingTheCallerEndsTheStartAndStopsTheInterfaceOnce() async {
        let fake = FakeDHCPInterface()
        let server = server(fake)
        let task = Task { try await server.start(on: Self.network) }
        while !fake.isWaitingForCompletion {
            await Task.yield()
        }
        let clock = ContinuousClock()
        let started = clock.now
        task.cancel()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(clock.now - started < .seconds(1))
        fake.complete(with: FakeDHCPInterface.answer())
        await drain(server)
        #expect(fake.stops == 1)
        #expect(fake.eventCallbacks == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func aRefusedEventCallbackFailsTheStartAndStopsTheInterfaceOnce() async {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer(), eventStatus: .VMNET_INVALID_ARGUMENT)
        let server = server(fake)
        await #expect(throws: GuestDHCPServer.watchFailure(.VMNET_INVALID_ARGUMENT)) {
            try await server.start(on: Self.network)
        }
        await drain(server)
        #expect(fake.stops == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aStartThatReturnsNoInterfaceFailsWithoutAStop() async {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer(), returnsReference: false)
        let server = server(fake)
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_FAILURE)) {
            try await server.start(on: Self.network)
        }
        await drain(server)
        #expect(fake.stops == 0)
        #expect(fake.eventCallbacks == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func aStopDuringAPendingStartStopsTheInterfaceAndFailsTheStart() async {
        let fake = FakeDHCPInterface()
        let server = server(fake)
        let task = Task { try await server.start(on: Self.network) }
        while !fake.isWaitingForCompletion {
            await Task.yield()
        }
        await drain(server)
        fake.complete(with: FakeDHCPInterface.answer())
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_FAILURE)) {
            try await task.value
        }
        #expect(fake.stops == 1)
        #expect(fake.eventCallbacks == 0)
        await drain(server)
        #expect(fake.stops == 1)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondStartIsRefusedBeforeItCallsVmnet() async throws {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer())
        let server = server(fake)
        try await server.start(on: Self.network)
        await #expect(throws: RuntimeFailure.invalidState("the DHCP server is already started")) {
            try await server.start(on: Self.network)
        }
        #expect(fake.starts == 1)
        #expect(fake.stops == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func aSecondStartDuringAPendingStartIsRefusedAndTheFirstCompletes() async throws {
        let fake = FakeDHCPInterface()
        let server = server(fake)
        let first = Task { try await server.start(on: Self.network) }
        while !fake.isWaitingForCompletion {
            await Task.yield()
        }
        await #expect(throws: RuntimeFailure.invalidState("the DHCP server is already started")) {
            try await server.start(on: Self.network)
        }
        #expect(fake.starts == 1)
        fake.complete(with: FakeDHCPInterface.answer())
        try await first.value
        #expect(fake.eventCallbacks == 1)
        #expect(fake.stops == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func aStartIsAcceptedAfterAFailedStart() async throws {
        let fake = FakeDHCPInterface()
        let server = server(fake, timeout: .milliseconds(50))
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_FAILURE)) {
            try await server.start(on: Self.network)
        }
        await #expect(throws: GuestDHCPServer.startFailure(.VMNET_FAILURE)) {
            try await server.start(on: Self.network)
        }
        #expect(fake.starts == 2)
    }

    @Test(.timeLimit(.minutes(1)))
    func aStartIsAcceptedAfterAStop() async throws {
        let fake = FakeDHCPInterface(answer: FakeDHCPInterface.answer())
        let server = server(fake)
        try await server.start(on: Self.network)
        server.stop()
        try await server.start(on: Self.network)
        #expect(fake.starts == 2)
        #expect(fake.eventCallbacks == 2)
    }

    /// A network reference the fake never dereferences.
    private static var network: vmnet_network_ref { vmnet_network_ref(bitPattern: 0x2000)! }

    private static func respond(_ frame: [UInt8]) -> (request: DHCPMessage.Kind, replyKind: DHCPMessage.Kind, reply: [UInt8])? {
        GuestDHCPServer.respond(to: frame, lease: lease, serverMAC: server)
    }
}
