import Foundation

public enum ProtocolError: Error, LocalizedError, Equatable {
    case writesDisabled(command: String)
    case commandNotAllowed(vendor: UInt16, command: UInt16)
    case invalidFrame(String)
    case unexpectedPayload(command: String, expected: String, raw: Data)
    case errorPDU(command: String, code: UInt8, raw: Data)
    case timeout(command: String)
    case unexpectedVendor(UInt16)
    case firmwareTooOld(FirmwareVersion)
    case notTW4(String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .writesDisabled(let command):
            return "Writes are disabled. Refused \(command)."
        case .commandNotAllowed(let vendor, let command):
            return String(format: "Command 0x%04X:0x%04X is not on the read allowlist.", vendor, command)
        case .invalidFrame(let detail):
            return "Invalid GAIA frame: \(detail)"
        case .unexpectedPayload(let command, let expected, let raw):
            return "Unexpected payload for \(command). Expected \(expected). Raw: \(Hex.string(raw))"
        case .errorPDU(let command, let code, let raw):
            return String(format: "Error PDU for %@. Code 0x%02X (%@). Raw: %@", command, code, Self.gaiaStatusName(code), Hex.string(raw))
        case .timeout(let command):
            return "Timed out waiting for \(command)."
        case .unexpectedVendor(let vendor):
            return String(format: "Unexpected vendor 0x%04X.", vendor)
        case .firmwareTooOld(let version):
            return "Firmware \(version) is below the supported latest generation 5.13.1."
        case .notTW4(let model):
            return "Model ID is not TW4: \(model)"
        case .transport(let detail):
            return detail
        }
    }

    private static func gaiaStatusName(_ code: UInt8) -> String {
        switch code {
        case 0x00: return "success"
        case 0x01: return "not supported"
        case 0x02: return "not authenticated"
        case 0x03: return "insufficient resources"
        case 0x04: return "authenticating"
        case 0x05: return "invalid parameter"
        case 0x06: return "incorrect state"
        case 0x07: return "in progress"
        default: return "unknown status"
        }
    }
}

public struct FirmwareVersion: Equatable, Comparable, CustomStringConvertible {
    public var major: UInt16
    public var minor: UInt16
    public var patch: UInt16

    public static let minimumSupported = FirmwareVersion(major: 5, minor: 13, patch: 1)

    public init(major: UInt16, minor: UInt16, patch: UInt16) {
        self.major = major
        self.minor = minor
        self.patch = patch
    }

    public var description: String { "\(major).\(minor).\(patch)" }

    public static func < (lhs: FirmwareVersion, rhs: FirmwareVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }
}
