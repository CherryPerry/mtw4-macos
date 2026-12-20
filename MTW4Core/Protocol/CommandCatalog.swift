import Foundation

public struct GaiaCommandID: Hashable {
    public var vendor: UInt16
    public var command: UInt16

    public init(vendor: UInt16, command: UInt16) {
        self.vendor = vendor
        self.command = command
    }

    public var label: String {
        String(format: "0x%04X:0x%04X", vendor, command)
    }
}

public struct ReadRequest: Equatable {
    public var name: String
    public var vendor: UInt16
    public var command: UInt16
    public var payload: Data
    public var writable: Bool
    public var writeCommand: UInt16?
    public var timeout: TimeInterval

    public init(
        name: String,
        vendor: UInt16,
        command: UInt16,
        payload: Data,
        writable: Bool,
        writeCommand: UInt16?,
        timeout: TimeInterval
    ) {
        self.name = name
        self.vendor = vendor
        self.command = command
        self.payload = payload
        self.writable = writable
        self.writeCommand = writeCommand
        self.timeout = timeout
    }

    public var id: GaiaCommandID { GaiaCommandID(vendor: vendor, command: command) }

    public var commandLabel: String {
        if payload.isEmpty {
            return id.label
        }
        return "\(id.label) [\(Hex.string(payload))]"
    }
}

public enum CommandCatalog {
    public static let longTimeout: TimeInterval = 10
    public static let defaultTimeout: TimeInterval = 6

    public static let blockedCommands: Set<GaiaCommandID> = [
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x0007),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x0040),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x0200),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x0201),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x0302),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x060F),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x080E),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x080F),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1003),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1402),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1403),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1405),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1406),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1600),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1604),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1A02),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1A03),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1C00),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1E00),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1E01),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2009),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A02),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A03),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A04),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A05),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A23),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A24),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2C00),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2C01),
        GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2C02),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0007),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0009),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x000A),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x000D),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0803),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0804),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0C00),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0C01),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x0C02),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x1800),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x1801),
        GaiaCommandID(vendor: GaiaVendor.qualcomm, command: 0x1802),
    ]

    public static func read(
        _ name: String,
        vendor: UInt16 = GaiaVendor.sennheiser,
        command: UInt16,
        payload: Data = Data(),
        writable: Bool = false,
        writeCommand: UInt16? = nil,
        timeout: TimeInterval = defaultTimeout
    ) -> ReadRequest {
        ReadRequest(
            name: name,
            vendor: vendor,
            command: command,
            payload: payload,
            writable: writable,
            writeCommand: writeCommand,
            timeout: timeout
        )
    }

    public static let identityReads: [ReadRequest] = [
        read("Core API version", vendor: GaiaVendor.qualcomm, command: 0x0000, timeout: longTimeout),
        read("Model ID", command: 0x1206, timeout: longTimeout),
        read("System release", command: 0x1201, timeout: longTimeout),
    ]

    public static let batteryRead = read("Battery", command: 0x0603, timeout: longTimeout)
    public static let ancStatusRead = read("ANC status", command: 0x1A05, writable: true, writeCommand: 0x1A04)
    public static let ancModesRead = read("ANC modes", command: 0x1A01, writable: true, writeCommand: 0x1A00)
    public static let transparentHearingStatusRead = read("Transparent Hearing status", command: 0x1805, writable: true, writeCommand: 0x1804)

    public static var statusReads: [ReadRequest] {
        [batteryRead, ancStatusRead, ancModesRead, transparentHearingStatusRead]
    }

    public static func staticReadsAfterGate() -> [ReadRequest] {
        var requests: [ReadRequest] = [
            read("Firmware versions TW", command: 0x1202, timeout: longTimeout),
            read("HW revision", command: 0x1200),
            read("Serial number", vendor: GaiaVendor.qualcomm, command: 0x0003),
            read("Primary side", command: 0x0041),
            read("Supported features", vendor: GaiaVendor.qualcomm, command: 0x0001),
            batteryRead,
            read("Charging", command: 0x0602),
            read("Battery types", command: 0x060E),
            read("Power-off timer", command: 0x0601, payload: Data([0x00]), writable: true, writeCommand: 0x0600),
            read("Eco mode", command: 0x0609, writable: true, writeCommand: 0x0608),
            read("Battery protection", command: 0x060B, writable: true, writeCommand: 0x060A),
            read("Codec", command: 0x0800),
            read("Sample rate", command: 0x081A),
            read("Audio mode", command: 0x0804, writable: true, writeCommand: 0x0803),
            read("Prompt mode", command: 0x0802, writable: true, writeCommand: 0x0801),
            read("Prompt language", command: 0x0807),
            read("Available prompt languages", command: 0x0808),
            read("Prompt language versions left", command: 0x0809, payload: Data([0x00])),
            read("Prompt language versions right", command: 0x0809, payload: Data([0x01])),
            read("Sidetone", command: 0x0806, writable: true, writeCommand: 0x0805),
            read("Low latency", command: 0x0818, writable: true, writeCommand: 0x0817),
            read("aptX Lossless", command: 0x0408, writable: true, writeCommand: 0x0407),
            read("BT compatibility", command: 0x0406, writable: true, writeCommand: 0x0405),
            read("Smart pause", command: 0x080D, writable: true, writeCommand: 0x080C),
            read("Auto accept call", command: 0x080B, writable: true, writeCommand: 0x080A),
            read("Physical state", command: 0x0402),
            ancStatusRead,
            ancModesRead,
            transparentHearingStatusRead,
            read("Transparent Hearing level", command: 0x1803, writable: true, writeCommand: 0x1802),
            read("Transparent Hearing pause-music", command: 0x1801, writable: true, writeCommand: 0x1800),
            read("EQ configuration", command: 0x1000),
        ]

        for band in 0..<5 {
            requests.append(
                read("EQ band \(band)", command: 0x1002, payload: Data([UInt8(band)]), writable: true, writeCommand: 0x1001)
            )
        }

        requests.append(contentsOf: [
            read("EQ submode", command: 0x1009, writable: true, writeCommand: 0x1008),
            read("Touch lock", command: 0x1607, writable: true, writeCommand: 0x1606),
            read("MMI is default", command: 0x1605),
        ])

        let mmiPatterns: [(UInt8, String)] = [
            (1, "single tap"),
            (2, "double tap"),
            (3, "triple tap"),
            (4, "hold"),
        ]
        for button: UInt8 in [0, 1] {
            let side = button == 0 ? "right" : "left"
            for (pattern, label) in mmiPatterns {
                requests.append(
                    read(
                        "MMI \(side) \(label)",
                        command: 0x1601,
                        payload: Data([button, pattern]),
                        writable: true,
                        writeCommand: 0x1600
                    )
                )
            }
        }

        requests.append(contentsOf: [
            read("Paired list size", command: 0x1400, timeout: longTimeout),
            read("Paired max connections", command: 0x1409),
            read("Paired own index", command: 0x1407),
            read("Personalization mode", command: 0x2001, writable: true, writeCommand: 0x2000),
            read("Personalization threshold", command: 0x2003, writable: true, writeCommand: 0x2002),
            read("Personalization ratio", command: 0x2005, writable: true, writeCommand: 0x2004),
            read("Personalization gains", command: 0x2007, writable: true, writeCommand: 0x2006),
            read("Find device ringing right", command: 0x2C03, payload: Data([0x00])),
            read("Find device ringing left", command: 0x2C03, payload: Data([0x01])),
            read("Auracast source IDs", command: 0x2A22),
            read("Auracast scan status", command: 0x2A25),
            read("Case HW version", command: 0x1203),
            read("Case SW version", command: 0x1204),
            read("Case serial", command: 0x1205),
        ])

        return requests
    }

    public static func pairedDeviceReads(count: Int) -> [ReadRequest] {
        (0..<count).flatMap { index -> [ReadRequest] in
            let payload = Data([UInt8(index)])
            return [
                read("Paired device \(index) info", command: 0x1401, payload: payload, timeout: longTimeout),
                read("Paired device \(index) status", command: 0x1404, payload: payload),
            ]
        }
    }

    public static func auracastReceiveState(sourceID: UInt8) -> ReadRequest {
        read("Auracast receive state \(sourceID)", command: 0x2A21, payload: Data([sourceID]))
    }

    public static func supportedFeaturesNext() -> ReadRequest {
        read("Supported features next", vendor: GaiaVendor.qualcomm, command: 0x0002)
    }

    public static var allowedReads: Set<GaiaCommandID> {
        var ids = Set(identityReads.map(\.id))
        ids.formUnion(staticReadsAfterGate().map(\.id))
        ids.insert(supportedFeaturesNext().id)
        ids.insert(GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1401))
        ids.insert(GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x1404))
        ids.insert(GaiaCommandID(vendor: GaiaVendor.sennheiser, command: 0x2A21))
        return ids
    }

    public static func assertReadable(_ request: ReadRequest) throws {
        if blockedCommands.contains(request.id) {
            throw ProtocolError.commandNotAllowed(vendor: request.vendor, command: request.command)
        }
        if request.command & 0x0180 != 0 {
            throw ProtocolError.commandNotAllowed(vendor: request.vendor, command: request.command)
        }
        guard allowedReads.contains(request.id) else {
            throw ProtocolError.commandNotAllowed(vendor: request.vendor, command: request.command)
        }
    }

    public static func write(_ name: String, vendor: UInt16 = GaiaVendor.sennheiser, command: UInt16, payload: Data) throws -> Never {
        throw ProtocolError.writesDisabled(command: "\(name) \(GaiaCommandID(vendor: vendor, command: command).label) [\(Hex.string(payload))]")
    }
}
