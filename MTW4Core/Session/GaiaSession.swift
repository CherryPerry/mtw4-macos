import Foundation

@MainActor
public final class GaiaSession {
    public private(set) var generation: UInt64 = 0
    public private(set) var isOpen = false
    public var onNotification: ((GaiaPDU) -> Void)?
    public var onClosed: ((Error) -> Void)?

    private let transport: any GaiaTransport
    private var commandLocked = false
    private var handlingClose = false

    public init(transport: any GaiaTransport) {
        self.transport = transport
        transport.onUnsolicited = { [weak self] pdu in
            Task { @MainActor in
                self?.handleUnsolicited(pdu)
            }
        }
        transport.onClosed = { [weak self] in
            Task { @MainActor in
                self?.handleTransportClosed()
            }
        }
    }

    @discardableResult
    public func open(address: String, notificationFeatures: [UInt8]) async throws -> [(ReadRequest, GaiaPDU)] {
        generation += 1
        let current = generation
        isOpen = false
        try await transport.connect(address: address)
        try check(current)

        var identity: [(ReadRequest, GaiaPDU)] = []
        for request in CommandCatalog.identityReads {
            let pdu = try await send(generation: current) {
                try await self.transport.request(request)
            }
            _ = try Decoders.decode(request: request, payload: pdu.payload)
            if request.command == 0x1201 {
                let version = try Decoders.decodeFirmware(pdu.payload, request: request)
                if version < FirmwareVersion.minimumSupported {
                    throw ProtocolError.firmwareTooOld(version)
                }
            }
            identity.append((request, pdu))
        }

        for request in CommandCatalog.registerNotifications(notificationFeatures) {
            _ = try await send(generation: current) {
                try await self.transport.request(request)
            }
        }

        try check(current)
        isOpen = true
        return identity
    }

    public func request(_ request: ReadRequest) async throws -> GaiaPDU {
        try await send(generation: generation) {
            try await self.transport.request(request)
        }
    }

    public func write(_ request: WriteRequest) async throws -> GaiaPDU {
        try await send(generation: generation) {
            try await self.transport.write(request)
        }
    }

    public func disconnect() {
        generation += 1
        isOpen = false
        commandLocked = false
        transport.disconnect()
    }

    public func failClosed(_ error: Error) {
        disconnect()
        onClosed?(error)
    }

    private func send(generation current: UInt64, _ work: () async throws -> GaiaPDU) async throws -> GaiaPDU {
        try check(current)
        guard !commandLocked else {
            throw ProtocolError.transport("A GAIA command is already in flight.")
        }
        commandLocked = true
        defer {
            if current == generation {
                commandLocked = false
            }
        }
        let pdu = try await work()
        try check(current)
        return pdu
    }

    private func check(_ current: UInt64) throws {
        guard current == generation else {
            throw ProtocolError.transport("Session was replaced.")
        }
    }

    private func handleUnsolicited(_ pdu: GaiaPDU) {
        guard isOpen || commandLocked else { return }
        if pdu.packetType == .notification {
            onNotification?(pdu)
            return
        }
        failClosed(
            ProtocolError.invalidFrame(
                String(
                    format: "Unsolicited PDU vendor 0x%04X command 0x%04X payload %@",
                    pdu.vendor,
                    pdu.command,
                    Hex.string(pdu.payload)
                )
            )
        )
    }

    private func handleTransportClosed() {
        guard !handlingClose else { return }
        guard isOpen || commandLocked else { return }
        handlingClose = true
        failClosed(ProtocolError.transport("RFCOMM channel closed."))
        handlingClose = false
    }
}
