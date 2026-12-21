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

public enum ANCProductMode: String, Equatable, CaseIterable, Identifiable {
    case off = "Off"
    case on = "On"
    case antiWind = "Anti-wind"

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

    public var ancProductMode: ANCProductMode {
        if !ancEnabled {
            return .off
        }
        if ancModes.antiWind > 0 {
            return .antiWind
        }
        return .on
    }
}
