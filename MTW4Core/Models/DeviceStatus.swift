import Foundation

public struct BatteryLevels: Equatable {
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?
    public var reportedCount: Int

    public init(left: Int?, right: Int?, caseLevel: Int?, reportedCount: Int) {
        self.left = left
        self.right = right
        self.caseLevel = caseLevel
        self.reportedCount = reportedCount
    }

    public var summary: String {
        var parts = ["L \(label(left))"]
        if reportedCount > 1 {
            parts.append("R \(label(right))")
        }
        if reportedCount > 2 {
            parts.append("Case \(label(caseLevel))")
        }
        return parts.joined(separator: " / ")
    }

    private func label(_ value: Int?) -> String {
        guard let value else { return "unknown" }
        return "\(value)%"
    }
}

public struct ANCModeTable: Equatable {
    public var antiWind: UInt8
    public var comfort: UInt8
    public var adaptive: UInt8

    public init(antiWind: UInt8, comfort: UInt8, adaptive: UInt8) {
        self.antiWind = antiWind
        self.comfort = comfort
        self.adaptive = adaptive
    }

    public var summary: String {
        "anti-wind \(antiWind), comfort \(comfort), adaptive \(adaptive)"
    }
}

public enum NoiseControlMode: String, Equatable, CaseIterable, Identifiable {
    case off = "Off"
    case anc = "ANC"
    case transparency = "Transparency"

    public var id: String { rawValue }
}

public struct DeviceStatus: Equatable {
    public var battery: BatteryLevels
    public var ancEnabled: Bool
    public var ancModes: ANCModeTable
    public var transparentHearingEnabled: Bool

    public init(
        battery: BatteryLevels,
        ancEnabled: Bool,
        ancModes: ANCModeTable,
        transparentHearingEnabled: Bool
    ) {
        self.battery = battery
        self.ancEnabled = ancEnabled
        self.ancModes = ancModes
        self.transparentHearingEnabled = transparentHearingEnabled
    }

    public var noiseControlMode: NoiseControlMode {
        if transparentHearingEnabled {
            return .transparency
        }
        if ancEnabled {
            return .anc
        }
        return .off
    }

    public var antiWindEnabled: Bool {
        ancModes.antiWind > 0
    }

    public func applyingNotification(_ pdu: GaiaPDU) throws -> DeviceStatus? {
        guard pdu.packetType == .notification, pdu.vendor == GaiaVendor.sennheiser else {
            return nil
        }
        var next = self
        switch pdu.command {
        case 0x0683:
            next.battery = try Decoders.decodeBatteryLevels(pdu.payload, request: CommandCatalog.batteryRead)
        case 0x1A85:
            next.ancEnabled = try Decoders.decodeANCEnabled(pdu.payload, request: CommandCatalog.ancStatusRead)
        case 0x1A81:
            next.ancModes = try Decoders.decodeANCModes(pdu.payload, request: CommandCatalog.ancModesRead)
        case 0x1885:
            next.transparentHearingEnabled = try Decoders.decodeTransparentHearingEnabled(
                pdu.payload,
                request: CommandCatalog.transparentHearingStatusRead
            )
        default:
            return nil
        }
        return next
    }

    public func applying(noiseControl mode: NoiseControlMode) -> DeviceStatus {
        var next = self
        switch mode {
        case .off:
            next.ancEnabled = false
            next.transparentHearingEnabled = false
        case .anc:
            next.ancEnabled = true
            next.transparentHearingEnabled = false
        case .transparency:
            next.transparentHearingEnabled = true
        }
        return next
    }

    public func applying(antiWind enabled: Bool) -> DeviceStatus {
        var next = self
        next.ancModes.antiWind = enabled ? 1 : 0
        return next
    }
}
