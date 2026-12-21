import Foundation

final class GaiaCommandSlot {
    struct Pending {
        var generation: UInt64
        var vendor: UInt16
        var command: UInt16
        var commandLabel: String
        var continuation: CheckedContinuation<GaiaPDU, Error>
    }

    private var nextGeneration: UInt64 = 0
    private(set) var pending: Pending?

    var isBusy: Bool { pending != nil }
    var currentGeneration: UInt64? { pending?.generation }

    func begin(
        vendor: UInt16,
        command: UInt16,
        commandLabel: String,
        continuation: CheckedContinuation<GaiaPDU, Error>
    ) throws -> UInt64 {
        guard pending == nil else {
            throw ProtocolError.transport("A GAIA command is already in flight.")
        }
        nextGeneration += 1
        pending = Pending(
            generation: nextGeneration,
            vendor: vendor,
            command: command,
            commandLabel: commandLabel,
            continuation: continuation
        )
        return nextGeneration
    }

    func takeMatching(vendor: UInt16, command: UInt16) -> Pending? {
        guard let pending else { return nil }
        let expectedResponse = pending.command | GaiaPacketType.response.rawValue
        let expectedError = pending.command | GaiaPacketType.error.rawValue
        guard pending.vendor == vendor, command == expectedResponse || command == expectedError else {
            return nil
        }
        self.pending = nil
        return pending
    }

    func take(generation: UInt64) -> Pending? {
        guard let pending, pending.generation == generation else { return nil }
        self.pending = nil
        return pending
    }

    func takeAny() -> Pending? {
        guard let pending else { return nil }
        self.pending = nil
        return pending
    }
}
