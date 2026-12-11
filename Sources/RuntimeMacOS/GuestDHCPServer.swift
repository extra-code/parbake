// SPDX-FileCopyrightText: 2026 Christian Semmelmann
// SPDX-License-Identifier: Apache-2.0

import Foundation
public import vmnet

/// Answers the DHCP requests of one guest on a vmnet network with its allocated address.
///
/// The server starts its own interface on the network, reads the frames there and writes a reply
/// to every DISCOVER and REQUEST from the guest's MAC address. It needs the virtualization
/// entitlement, and no access to the host's local network.
///
/// `@unchecked Sendable`: `queue` guards `interface`, `starting`, `stopped`, `serverMAC` and `maxPacketSize`; every read and
/// write of them runs on it.
public final class GuestDHCPServer: @unchecked Sendable {
    private let lease: DHCPMessage.Lease
    private let onReply: @Sendable (DHCPMessage.Kind, DHCPMessage.Kind) -> Void
    private let interfaceAPI: Interface
    private let startTimeout: Duration
    private let queue = DispatchQueue(label: "container-runtime-macos.dhcp")
    private var interface: interface_ref?
    /// Set by `stop`; a start that is still waiting for vmnet stops its interface instead of storing it.
    private var stopped = false
    /// True from the entry of a `start` until it has stored its interface or failed; a second `start` is refused meanwhile.
    private var starting = false
    private var serverMAC: [UInt8] = []
    private var maxPacketSize = 1518

    /// Creates a server for `lease`; `onReply` receives the kind of each request and of its reply.
    public convenience init(lease: DHCPMessage.Lease, onReply: @escaping @Sendable (DHCPMessage.Kind, DHCPMessage.Kind) -> Void = { _, _ in }) {
        self.init(lease: lease, interface: .live, startTimeout: .seconds(10), onReply: onReply)
    }

    init(
        lease: DHCPMessage.Lease, interface: Interface, startTimeout: Duration,
        onReply: @escaping @Sendable (DHCPMessage.Kind, DHCPMessage.Kind) -> Void = { _, _ in }
    ) {
        self.lease = lease
        self.interfaceAPI = interface
        self.startTimeout = startTimeout
        self.onReply = onReply
    }

    /// Starts the server's interface on `network`.
    ///
    /// Every failure after vmnet returned an interface stops that interface on the server's queue
    /// without blocking the caller. A `stop()` takes effect on a start that has begun, and a `stop()`
    /// issued before `start` begins does not cancel that later start.
    ///
    /// - Throws: `startFailure` when vmnet reports a failure, answers no MAC address, does not answer
    ///   within the start timeout or `stop` ran meanwhile, `watchFailure` when the event callback is refused,
    ///   `RuntimeFailure.invalidState` when the server already holds an interface or another start is
    ///   in progress, or `CancellationError`
    ///   when the calling task is cancelled.
    public func start(on network: vmnet_network_ref) async throws {
        let isRefused = queue.sync {
            if starting || interface != nil {
                return true
            }
            stopped = false
            starting = true
            return false
        }
        guard !isRefused else {
            throw RuntimeFailure.invalidState("the DHCP server is already started")
        }
        let answer = CallbackWait<Interface.StartAnswer>()
        guard let started = interfaceAPI.start(network, queue, { answer.finish(.success($0)) }) else {
            queue.async { self.starting = false }
            throw Self.startFailure(.VMNET_FAILURE)
        }
        // The reference is an opaque handle; this function only passes it to vmnet and to blocks on `queue`.
        nonisolated(unsafe) let interface = started
        let result: Interface.StartAnswer
        do {
            result = try await answer.wait(timeout: startTimeout) { Self.startFailure(.VMNET_FAILURE) }
        } catch {
            discard(interface)
            throw error
        }
        guard result.status == .VMNET_SUCCESS, result.mac.count == 6 else {
            discard(interface)
            throw Self.startFailure(result.status)
        }
        // Storing the interface and watching it happen in one block, so a `stop` cannot run between them.
        let watch: @Sendable () -> Void = { [weak self] in self?.readFrames() }
        let outcome: vmnet_return_t? = await withCheckedContinuation { continuation in
            queue.async {
                self.starting = false
                guard !self.stopped else {
                    self.interfaceAPI.stop(interface, self.queue) { _ in }
                    continuation.resume(returning: nil)
                    return
                }
                self.interface = interface
                self.serverMAC = result.mac
                self.maxPacketSize = result.packetSize
                let status = self.interfaceAPI.setEventCallback(interface, self.queue, watch)
                if status != .VMNET_SUCCESS {
                    self.interface = nil
                    self.interfaceAPI.stop(interface, self.queue) { _ in }
                }
                continuation.resume(returning: status)
            }
        }
        guard let status = outcome else {
            throw Self.startFailure(.VMNET_FAILURE)
        }
        guard status == .VMNET_SUCCESS else {
            throw Self.watchFailure(status)
        }
    }

    /// Ends the start in progress and stops its interface, which was never stored, on `queue`.
    private func discard(_ reference: interface_ref) {
        // The reference is an opaque handle; this function only passes it to vmnet on `queue`.
        nonisolated(unsafe) let interface = reference
        queue.async {
            self.starting = false
            self.interfaceAPI.stop(interface, self.queue) { _ in }
        }
    }

    /// The three vmnet calls the server makes, so a test can stand in for vmnet.
    struct Interface: Sendable {
        /// What the start completion delivers: the status, the MAC address (empty when absent or
        /// unparsable) and the maximum packet size.
        struct StartAnswer: Sendable {
            var status: vmnet_return_t
            var mac: [UInt8]
            var packetSize: Int
        }

        /// Starts an interface on a network; the completion runs on the queue. Nil when vmnet returns no interface.
        var start: @Sendable (vmnet_network_ref, DispatchQueue, @escaping @Sendable (StartAnswer) -> Void) -> interface_ref?
        /// Sets or, with a nil queue and handler, clears the callback for available packets.
        var setEventCallback: @Sendable (interface_ref, DispatchQueue?, (@Sendable () -> Void)?) -> vmnet_return_t
        /// Stops an interface; the completion runs on the queue.
        var stop: @Sendable (interface_ref, DispatchQueue, @escaping @Sendable (vmnet_return_t) -> Void) -> Void

        static let live = Interface(
            start: { network, queue, completion in
                let description = xpc_dictionary_create(nil, nil, 0)
                return vmnet_interface_start_with_network(network, description, queue) { status, parameters in
                    var answer = StartAnswer(status: status, mac: [], packetSize: 1518)
                    if let parameters {
                        let address = xpc_dictionary_get_string(parameters, vmnet_mac_address_key).map { String(cString: $0) }
                        let size = xpc_dictionary_get_uint64(parameters, vmnet_max_packet_size_key)
                        let settings = GuestDHCPServer.interfaceSettings(macAddress: address, maxPacketSize: size, defaultPacketSize: answer.packetSize)
                        answer.mac = settings.mac ?? answer.mac
                        answer.packetSize = settings.packetSize
                    }
                    completion(answer)
                }
            },
            setEventCallback: { interface, queue, handler in
                guard let handler else {
                    return vmnet_interface_set_event_callback(interface, .VMNET_INTERFACE_PACKETS_AVAILABLE, queue, nil)
                }
                return vmnet_interface_set_event_callback(interface, .VMNET_INTERFACE_PACKETS_AVAILABLE, queue) { _, _ in handler() }
            },
            stop: { interface, queue, completion in
                _ = vmnet_stop_interface(interface, queue, completion)
            }
        )
    }

    static func startFailure(_ status: vmnet_return_t) -> RuntimeFailure {
        .internalError("failed to start the DHCP interface on the vmnet network, status \(status.rawValue)")
    }

    static func watchFailure(_ status: vmnet_return_t) -> RuntimeFailure {
        .internalError("failed to watch the DHCP interface, status \(status.rawValue)")
    }

    /// Stops the server's interface.
    public func stop() {
        queue.sync {
            stopped = true
            guard let interface else {
                return
            }
            _ = interfaceAPI.setEventCallback(interface, nil, nil)
            interfaceAPI.stop(interface, queue) { _ in }
            self.interface = nil
        }
    }

    /// Reads every waiting frame and answers the guest's requests; runs on `queue`.
    private func readFrames() {
        guard let interface else {
            return
        }
        var buffer = [UInt8](repeating: 0, count: maxPacketSize)
        while true {
            let frame: [UInt8]? = buffer.withUnsafeMutableBytes { bytes in
                var vector = iovec(iov_base: bytes.baseAddress, iov_len: bytes.count)
                return withUnsafeMutablePointer(to: &vector) { vectorPointer in
                    var packet = vmpktdesc(vm_pkt_size: bytes.count, vm_pkt_iov: vectorPointer, vm_pkt_iovcnt: 1, vm_flags: 0)
                    var count: Int32 = 1
                    guard vmnet_read(interface, &packet, &count) == .VMNET_SUCCESS, count == 1 else {
                        return nil
                    }
                    return Array(bytes.prefix(packet.vm_pkt_size))
                }
            }
            guard let frame else {
                return
            }
            guard let answer = Self.respond(to: frame, lease: lease, serverMAC: serverMAC) else {
                continue
            }
            write(answer.reply, on: interface)
            onReply(answer.request, answer.replyKind)
        }
    }

    /// The kind of the request in `frame`, the kind of its reply and the reply frame, or nil when
    /// the frame is no client message or comes from another client than the lease's.
    static func respond(to frame: [UInt8], lease: DHCPMessage.Lease, serverMAC: [UInt8]) -> (
        request: DHCPMessage.Kind, replyKind: DHCPMessage.Kind, reply: [UInt8]
    )? {
        guard let request = DHCPMessage.parse(frame),
            let reply = DHCPMessage.reply(to: request, lease: lease, serverMAC: serverMAC)
        else {
            return nil
        }
        return (request.kind, reply.kind, reply.frame)
    }

    /// The interface's MAC address and maximum packet size from the start callback's parameters:
    /// an address that is absent gives a nil `mac`, one that does not parse gives an empty one, and
    /// a size of zero keeps `defaultPacketSize`.
    static func interfaceSettings(macAddress: String?, maxPacketSize: UInt64, defaultPacketSize: Int) -> (mac: [UInt8]?, packetSize: Int) {
        (macAddress.map { DHCPMessage.mac($0) ?? [] }, maxPacketSize > 0 ? Int(maxPacketSize) : defaultPacketSize)
    }

    private func write(_ frame: [UInt8], on interface: interface_ref) {
        var frame = frame
        frame.withUnsafeMutableBytes { bytes in
            var vector = iovec(iov_base: bytes.baseAddress, iov_len: bytes.count)
            withUnsafeMutablePointer(to: &vector) { vectorPointer in
                var packet = vmpktdesc(vm_pkt_size: bytes.count, vm_pkt_iov: vectorPointer, vm_pkt_iovcnt: 1, vm_flags: 0)
                var count: Int32 = 1
                _ = vmnet_write(interface, &packet, &count)
            }
        }
    }
}
