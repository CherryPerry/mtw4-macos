import Foundation

public enum GaiaFraming {
    public static let startOfFrame: UInt8 = 0xFF
    public static let protocolVersion: UInt8 = 0x03
    public static let maxInnerPDULength = 254

    public static func encode(_ pdu: GaiaPDU) throws -> Data {
        let inner = pdu.encodeInner()
        guard inner.count <= maxInnerPDULength else {
            throw ProtocolError.invalidFrame("inner PDU length \(inner.count) exceeds 254")
        }
        let payloadLength = inner.count - 4
        guard payloadLength <= 250 else {
            throw ProtocolError.invalidFrame("payload length \(payloadLength) exceeds short-header maximum")
        }
        var frame = Data([startOfFrame, protocolVersion, 0x00, UInt8(payloadLength)])
        frame.append(inner)
        return frame
    }
}

public final class GaiaDeframer {
    private var buffer = Data()

    public init() {}

    public func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    public func push(_ bytes: Data) throws -> [GaiaPDU] {
        buffer.append(bytes)
        var frames: [GaiaPDU] = []

        while true {
            guard let start = buffer.firstIndex(of: GaiaFraming.startOfFrame) else {
                buffer.removeAll(keepingCapacity: true)
                break
            }
            if start > buffer.startIndex {
                buffer.removeSubrange(buffer.startIndex..<start)
            }
            guard buffer.count >= 4 else { break }

            let version = buffer[buffer.startIndex + 1]
            let flags = buffer[buffer.startIndex + 2]
            if version != GaiaFraming.protocolVersion {
                throw ProtocolError.invalidFrame(String(format: "protocol version 0x%02X, expected 0x03", version))
            }
            if flags != 0x00 {
                throw ProtocolError.invalidFrame(String(format: "flags 0x%02X, expected 0x00 (no checksum, 8-bit length)", flags))
            }

            let payloadLength = Int(buffer[buffer.startIndex + 3])
            let frameLength = 4 + 4 + payloadLength
            guard buffer.count >= frameLength else { break }

            let inner = buffer.subdata(in: (buffer.startIndex + 4)..<(buffer.startIndex + frameLength))
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + frameLength))
            let pdu = try GaiaPDU.decodeInner(inner)
            if pdu.vendor != GaiaVendor.sennheiser && pdu.vendor != GaiaVendor.qualcomm {
                throw ProtocolError.unexpectedVendor(pdu.vendor)
            }
            frames.append(pdu)
        }

        return frames
    }
}
