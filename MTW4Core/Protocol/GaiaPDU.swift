import Foundation

public enum GaiaVendor {
    public static let qualcomm: UInt16 = 0x001D
    public static let sennheiser: UInt16 = 0x0495
}

public enum GaiaPacketType: UInt16 {
    case command = 0x0000
    case notification = 0x0080
    case response = 0x0100
    case error = 0x0180
}

public struct GaiaPDU: Equatable {
    public var vendor: UInt16
    public var command: UInt16
    public var payload: Data

    public init(vendor: UInt16, command: UInt16, payload: Data) {
        self.vendor = vendor
        self.command = command
        self.payload = payload
    }

    public var packetType: GaiaPacketType? {
        GaiaPacketType(rawValue: command & 0x0180)
    }

    public var baseCommand: UInt16 {
        command & ~0x0180
    }

    public var responseID: UInt16 { baseCommand | GaiaPacketType.response.rawValue }
    public var errorID: UInt16 { baseCommand | GaiaPacketType.error.rawValue }
    public var notificationID: UInt16 { baseCommand | GaiaPacketType.notification.rawValue }

    public func encodeInner() -> Data {
        var data = Data()
        data.append(UInt8(vendor >> 8))
        data.append(UInt8(vendor & 0xFF))
        data.append(UInt8(command >> 8))
        data.append(UInt8(command & 0xFF))
        data.append(payload)
        return data
    }

    public static func decodeInner(_ data: Data) throws -> GaiaPDU {
        guard data.count >= 4 else {
            throw ProtocolError.invalidFrame("inner PDU shorter than 4 bytes")
        }
        let vendor = UInt16(data[data.startIndex]) << 8 | UInt16(data[data.startIndex + 1])
        let command = UInt16(data[data.startIndex + 2]) << 8 | UInt16(data[data.startIndex + 3])
        let payload = data.dropFirst(4)
        return GaiaPDU(vendor: vendor, command: command, payload: Data(payload))
    }
}
