import Foundation
@testable import MTW4Core

final class MemoryHeadset: GaiaTransport {
    var onUnsolicited: ((GaiaPDU) -> Void)?
    var onClosed: (() -> Void)?

    var replies: [UInt16: Data] = [:]
    var errorCodes: [UInt16: UInt8] = [:]
    var delayNanoseconds: UInt64 = 0
    var failNextWrite = false
    var hangNextCommand = false
    private(set) var isOpen = false
    private(set) var sent: [(vendor: UInt16, command: UInt16, payload: Data)] = []

    private let slot = GaiaCommandSlot()
    private var timeoutTask: Task<Void, Never>?
    private var closedError: ProtocolError?

    func connect(address: String) async throws {
        isOpen = true
        closedError = nil
    }

    func request(_ request: ReadRequest) async throws -> GaiaPDU {
        try CommandCatalog.assertSendable(request)
        return try await send(
            vendor: request.vendor,
            command: request.command,
            payload: request.payload,
            timeout: request.timeout,
            commandLabel: request.commandLabel
        )
    }

    func write(_ request: WriteRequest) async throws -> GaiaPDU {
        try CommandCatalog.assertWritable(request)
        return try await send(
            vendor: request.vendor,
            command: request.command,
            payload: request.payload,
            timeout: request.timeout,
            commandLabel: request.commandLabel
        )
    }

    func disconnect() {
        timeoutTask?.cancel()
        timeoutTask = nil
        if let pending = slot.takeAny() {
            pending.continuation.resume(throwing: ProtocolError.transport("Disconnected."))
        }
        isOpen = false
        closedError = nil
    }

    func drop() {
        timeoutTask?.cancel()
        timeoutTask = nil
        let error = ProtocolError.transport("RFCOMM channel closed.")
        closedError = error
        if let pending = slot.takeAny() {
            pending.continuation.resume(throwing: error)
        }
        isOpen = false
        onClosed?()
    }

    func emit(_ pdu: GaiaPDU) {
        if let pending = slot.takeMatching(vendor: pdu.vendor, command: pdu.command) {
            timeoutTask?.cancel()
            timeoutTask = nil
            if pdu.command == pending.command | GaiaPacketType.error.rawValue {
                let code = pdu.payload.first ?? 0xFF
                pending.continuation.resume(
                    throwing: ProtocolError.errorPDU(command: pending.commandLabel, code: code, raw: pdu.payload)
                )
            } else {
                pending.continuation.resume(returning: pdu)
            }
            return
        }
        onUnsolicited?(pdu)
    }

    func emitNotification(command: UInt16, payload: Data, vendor: UInt16 = GaiaVendor.sennheiser) {
        emit(GaiaPDU(vendor: vendor, command: command, payload: payload))
    }

    private func send(
        vendor: UInt16,
        command: UInt16,
        payload: Data,
        timeout: TimeInterval,
        commandLabel: String
    ) async throws -> GaiaPDU {
        try await withCheckedThrowingContinuation { continuation in
            if let closedError {
                continuation.resume(throwing: closedError)
                return
            }
            guard isOpen else {
                continuation.resume(throwing: ProtocolError.transport("RFCOMM channel is not open."))
                return
            }
            do {
                let generation = try slot.begin(
                    vendor: vendor,
                    command: command,
                    commandLabel: commandLabel,
                    continuation: continuation
                )
                sent.append((vendor, command, payload))
                if failNextWrite {
                    failNextWrite = false
                    if let pending = slot.takeAny() {
                        pending.continuation.resume(throwing: ProtocolError.transport("RFCOMM write failed."))
                    }
                    return
                }
                scheduleTimeout(generation: generation, timeout: timeout, commandLabel: commandLabel)
                if hangNextCommand {
                    hangNextCommand = false
                    return
                }
                Task {
                    if delayNanoseconds > 0 {
                        try? await Task.sleep(nanoseconds: delayNanoseconds)
                    }
                    self.reply(vendor: vendor, command: command)
                }
            } catch {
                continuation.resume(throwing: error)
            }
        }
    }

    private func reply(vendor: UInt16, command: UInt16) {
        if let code = errorCodes[command] {
            emit(
                GaiaPDU(
                    vendor: vendor,
                    command: command | GaiaPacketType.error.rawValue,
                    payload: Data([code])
                )
            )
            return
        }
        let payload = replies[command] ?? Data()
        emit(
            GaiaPDU(
                vendor: vendor,
                command: command | GaiaPacketType.response.rawValue,
                payload: payload
            )
        )
    }

    private func scheduleTimeout(generation: UInt64, timeout: TimeInterval, commandLabel: String) {
        timeoutTask?.cancel()
        timeoutTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            guard let pending = self.slot.take(generation: generation) else { return }
            pending.continuation.resume(throwing: ProtocolError.timeout(command: commandLabel))
        }
    }
}
