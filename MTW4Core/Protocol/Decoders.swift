import Foundation

public struct DecodedValue: Equatable {
    public var text: String
    public var extras: [String: String] = [:]

    public init(text: String, extras: [String: String] = [:]) {
        self.text = text
        self.extras = extras
    }
}

public struct NotificationRowUpdate: Equatable {
    public var vendor: UInt16
    public var command: UInt16
    public var payload: Data
    public var responsePayload: Data
    public var decoded: DecodedValue
    public var rawHex: String

    public init(
        vendor: UInt16,
        command: UInt16,
        payload: Data,
        responsePayload: Data = Data(),
        decoded: DecodedValue,
        rawHex: String
    ) {
        self.vendor = vendor
        self.command = command
        self.payload = payload
        self.responsePayload = responsePayload
        self.decoded = decoded
        self.rawHex = rawHex
    }
}

public enum NotificationInterpretation: Equatable {
    case updates([NotificationRowUpdate])
    case logOnly(String)
    case unknown
}

public enum Decoders {
    public static func decode(request: ReadRequest, payload: Data) throws -> DecodedValue {
        switch (request.vendor, request.command) {
        case (GaiaVendor.qualcomm, 0x0000):
            let bytes = try exact(payload, count: 2, request: request, expected: "UINT8 major, UINT8 minor")
            guard bytes[0] == 3 else {
                throw unexpected(request, expected: "GAIA major version 3", payload: payload)
            }
            return DecodedValue(text: "GAIA \(bytes[0]).\(bytes[1])")

        case (GaiaVendor.sennheiser, 0x1206):
            let model = try decodeString(payload, request: request)
            guard model.uppercased().contains("MTW4") else {
                throw ProtocolError.notTW4(model)
            }
            return DecodedValue(text: model)

        case (GaiaVendor.sennheiser, 0x1201):
            let version = try decodeFirmware(payload, request: request)
            return DecodedValue(text: version.description)

        case (GaiaVendor.sennheiser, 0x1202):
            let bytes = try exact(payload, count: 6, request: request, expected: "6 UINT8 values")
            return DecodedValue(text: bytes.map(String.init).joined(separator: "."))

        case (GaiaVendor.sennheiser, 0x1200):
            let bytes = try exact(payload, count: 4, request: request, expected: "UINT16 left, UINT16 right")
            return DecodedValue(text: "L \(u16(bytes, 0)) / R \(u16(bytes, 2))")

        case (GaiaVendor.qualcomm, 0x0003):
            return DecodedValue(text: try decodeString(payload, request: request))

        case (GaiaVendor.sennheiser, 0x0041):
            let value = try uint8(payload, request: request)
            let label: String
            switch value {
            case 0: label = "both"
            case 1: label = "left"
            case 2: label = "right"
            default:
                throw unexpected(request, expected: "0 both, 1 left, 2 right", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.qualcomm, 0x0001), (GaiaVendor.qualcomm, 0x0002):
            return try decodeSupportedFeatures(payload, request: request)

        case (GaiaVendor.sennheiser, 0x0603):
            let levels = try decodeBatteryLevels(payload, request: request)
            return DecodedValue(text: levels.summary)

        case (GaiaVendor.sennheiser, 0x0602):
            let bytes = try exact(payload, count: 2, request: request, expected: "UINT8 left, UINT8 right")
            let left = try chargingLabel(bytes[0], request: request, payload: payload)
            let right = try chargingLabel(bytes[1], request: request, payload: payload)
            return DecodedValue(text: "L \(left) / R \(right)")

        case (GaiaVendor.sennheiser, 0x060E):
            guard !payload.isEmpty else {
                throw unexpected(request, expected: "repeating UINT8 battery types", payload: payload)
            }
            var labels: [String] = []
            for value in payload {
                guard let label = batteryTypeLabel(value) else {
                    throw unexpected(request, expected: "battery type 0...5 or 255", payload: payload)
                }
                labels.append(label)
            }
            return DecodedValue(text: labels.joined(separator: ", "))

        case (GaiaVendor.sennheiser, 0x0601):
            let bytes = try exact(payload, count: 3, request: request, expected: "UINT8 timer, UINT16 seconds")
            guard bytes[0] == request.payload.first else {
                throw unexpected(request, expected: "timer id \(request.payload.first ?? 0)", payload: payload)
            }
            return DecodedValue(text: "\(u16(bytes, 1)) s")

        case (GaiaVendor.sennheiser, 0x0609),
             (GaiaVendor.sennheiser, 0x060B),
             (GaiaVendor.sennheiser, 0x0818),
             (GaiaVendor.sennheiser, 0x0408),
             (GaiaVendor.sennheiser, 0x080D),
             (GaiaVendor.sennheiser, 0x080B),
             (GaiaVendor.sennheiser, 0x1A05),
             (GaiaVendor.sennheiser, 0x1805),
             (GaiaVendor.sennheiser, 0x1801),
             (GaiaVendor.sennheiser, 0x1607):
            return DecodedValue(text: try onOff(payload, request: request))

        case (GaiaVendor.sennheiser, 0x0800):
            let value = try uint8(payload, request: request)
            guard let label = codecLabel(value) else {
                throw unexpected(request, expected: "codec 0...10 or 255", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.sennheiser, 0x081A):
            let bytes = try exact(payload, count: 4, request: request, expected: "UINT32 sample rate")
            let rate = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
            return DecodedValue(text: "\(rate) Hz")

        case (GaiaVendor.sennheiser, 0x0804):
            let bytes = try exact(payload, count: 2, request: request, expected: "UINT16 audio mode")
            let mode = u16(bytes, 0)
            let label: String
            switch mode {
            case 0: label = "Off"
            case 1: label = "User EQ"
            case 2: label = "Speech"
            case 3: label = "Personalized sound"
            default:
                throw unexpected(request, expected: "audio mode 0...3", payload: payload)
            }
            return DecodedValue(text: "\(label) (\(mode))")

        case (GaiaVendor.sennheiser, 0x0802):
            let value = try uint8(payload, request: request)
            let label: String
            switch value {
            case 0: label = "tone+voice off"
            case 1: label = "tone on"
            case 2: label = "tone+voice on"
            default:
                throw unexpected(request, expected: "prompt mode 0...2", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.sennheiser, 0x0807):
            let value = try uint8(payload, request: request)
            guard let label = languageLabel(value) else {
                throw unexpected(request, expected: "language 0...7", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.sennheiser, 0x0808):
            guard !payload.isEmpty else {
                throw unexpected(request, expected: "repeating UINT8 language ids", payload: payload)
            }
            var labels: [String] = []
            for value in payload {
                guard let label = languageLabel(value) else {
                    throw unexpected(request, expected: "language ids 0...7", payload: payload)
                }
                labels.append(label)
            }
            return DecodedValue(text: labels.joined(separator: ", "))

        case (GaiaVendor.sennheiser, 0x0809):
            return try decodePromptVersions(payload, request: request)

        case (GaiaVendor.sennheiser, 0x0806):
            let value = try uint8(payload, request: request)
            guard value <= 3 else {
                throw unexpected(request, expected: "sidetone 0...3", payload: payload)
            }
            return DecodedValue(text: "\(value)")

        case (GaiaVendor.sennheiser, 0x0406):
            let value = try uint8(payload, request: request)
            switch value {
            case 0: return DecodedValue(text: "better audio")
            case 1: return DecodedValue(text: "better compatibility")
            default:
                throw unexpected(request, expected: "0 better audio, 1 better compatibility", payload: payload)
            }

        case (GaiaVendor.sennheiser, 0x0402):
            let bytes = try exact(payload, count: 2, request: request, expected: "UINT8 left, UINT8 right")
            let left = try physicalLabel(bytes[0], request: request, payload: payload)
            let right = try physicalLabel(bytes[1], request: request, payload: payload)
            return DecodedValue(text: "L \(left) / R \(right)")

        case (GaiaVendor.sennheiser, 0x1A01):
            let modes = try decodeANCModes(payload, request: request)
            return DecodedValue(text: modes.summary)

        case (GaiaVendor.sennheiser, 0x1A03):
            let value = try uint8(payload, request: request)
            guard value <= 100 else {
                throw unexpected(request, expected: "ANC transparency mix 0...100", payload: payload)
            }
            return DecodedValue(text: "\(value)")

        case (GaiaVendor.sennheiser, 0x1803):
            let value = try uint8(payload, request: request)
            guard value <= 100 else {
                throw unexpected(request, expected: "Transparent Hearing level 0...100", payload: payload)
            }
            return DecodedValue(text: "\(value)")

        case (GaiaVendor.sennheiser, 0x1000):
            return try decodeEQConfig(payload, request: request)

        case (GaiaVendor.sennheiser, 0x1002):
            let value = try int8(payload, request: request)
            guard (-60...60).contains(value) else {
                throw unexpected(request, expected: "EQ gain -60...60 centibel", payload: payload)
            }
            let db = Double(value) / 10.0
            return DecodedValue(text: String(format: "%.1f dB (%d cB)", db, value))

        case (GaiaVendor.sennheiser, 0x1009):
            let value = try uint8(payload, request: request)
            return DecodedValue(text: String(format: "0x%02X%@", value, value == 1 ? " (bass boost)" : ""))

        case (GaiaVendor.sennheiser, 0x1605):
            let value = try uint8(payload, request: request)
            switch value {
            case 0: return DecodedValue(text: "false")
            case 1: return DecodedValue(text: "true")
            default:
                throw unexpected(request, expected: "BOOL 0 or 1", payload: payload)
            }

        case (GaiaVendor.sennheiser, 0x1601):
            let bytes = try exact(payload, count: 3, request: request, expected: "UINT8 button, pattern, function")
            guard bytes[0] == request.payload[0], bytes[1] == request.payload[1] else {
                throw unexpected(request, expected: "matching button/pattern", payload: payload)
            }
            return DecodedValue(text: mmiFunctionLabel(bytes[2]))

        case (GaiaVendor.sennheiser, 0x1400):
            let bytes = try exact(payload, count: 2, request: request, expected: "UINT16 paired count")
            let count = Int(u16(bytes, 0))
            guard count <= 16 else {
                throw unexpected(request, expected: "paired count <= 16", payload: payload)
            }
            return DecodedValue(text: "\(count)", extras: ["count": "\(count)"])

        case (GaiaVendor.sennheiser, 0x1409), (GaiaVendor.sennheiser, 0x1407):
            return DecodedValue(text: "\(try uint8(payload, request: request))")

        case (GaiaVendor.sennheiser, 0x1401):
            return try decodePairedInfo(payload, request: request)

        case (GaiaVendor.sennheiser, 0x1404):
            let bytes = try exact(payload, count: 2, request: request, expected: "UINT8 index, UINT8 status")
            guard bytes[0] == request.payload.first else {
                throw unexpected(request, expected: "matching device index", payload: payload)
            }
            return DecodedValue(text: "index \(bytes[0]), status \(bytes[1])")

        case (GaiaVendor.sennheiser, 0x2001):
            let value = try uint8(payload, request: request)
            let label: String
            switch value {
            case 0: label = "not parameterized"
            case 1: label = "calibrating"
            case 2: label = "calibrated"
            case 3: label = "activation inhibited"
            default:
                throw unexpected(request, expected: "personalization mode 0...3", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.sennheiser, 0x2003), (GaiaVendor.sennheiser, 0x2005):
            let values = try real32Array(payload, count: 6, request: request)
            return DecodedValue(text: values.map { String(format: "%.4f", $0) }.joined(separator: ", "))

        case (GaiaVendor.sennheiser, 0x2007):
            let bytes = try exact(payload, count: 14, request: request, expected: "REAL32 x3 + UINT8 x + UINT8 y")
            let gains = try real32Array(Data(bytes[0..<12]), count: 3, request: request)
            return DecodedValue(text: "gains \(gains.map { String(format: "%.4f", $0) }.joined(separator: ", ")), x \(bytes[12]), y \(bytes[13])")

        case (GaiaVendor.sennheiser, 0x2C03):
            if payload.isEmpty {
                return DecodedValue(text: "empty response")
            }
            let bytes = try exact(payload, count: 2, request: request, expected: "empty or UINT8 ringing, UINT8 side")
            guard bytes[0] <= 1, bytes[1] <= 1 else {
                throw unexpected(request, expected: "ringing 0/1 and side 0/1", payload: payload)
            }
            let side = bytes[1] == 0 ? "right" : "left"
            return DecodedValue(text: "\(bytes[0] == 1 ? "ringing" : "idle") (\(side))")

        case (GaiaVendor.sennheiser, 0x2A22):
            return try decodeAuracastSourceIDs(payload, request: request)

        case (GaiaVendor.sennheiser, 0x2A25):
            let value = try uint8(payload, request: request)
            let label: String
            switch value {
            case 0: label = "stopped"
            case 1: label = "started"
            case 2: label = "in progress"
            case 3: label = "timeout"
            case 4: label = "failed"
            default:
                throw unexpected(request, expected: "scan state 0...4", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.sennheiser, 0x2A21):
            return try decodeAuracastReceiveState(payload, request: request)

        case (GaiaVendor.qualcomm, 0x0600):
            let value = try uint8(payload, request: request)
            let label: String
            switch value {
            case 0: label = "none"
            case 2: label = "Google"
            case 3: label = "Amazon"
            default:
                throw unexpected(request, expected: "assistant 0, 2, or 3", payload: payload)
            }
            return DecodedValue(text: label)

        case (GaiaVendor.qualcomm, 0x0602):
            guard let count = payload.first else {
                throw unexpected(request, expected: "count + assistant ids", payload: payload)
            }
            let ids = Array(payload.dropFirst())
            guard ids.count == Int(count) else {
                throw unexpected(request, expected: "assistant count matching remaining bytes", payload: payload)
            }
            return DecodedValue(text: ids.map { assistantLabel($0) }.joined(separator: ", "))

        case (GaiaVendor.sennheiser, 0x1203), (GaiaVendor.sennheiser, 0x1204):
            let bytes = try exact(payload, count: 3, request: request, expected: "UINT8 major, minor, patch")
            return DecodedValue(text: "\(bytes[0]).\(bytes[1]).\(bytes[2])")

        case (GaiaVendor.sennheiser, 0x1205):
            let bytes = try exact(payload, count: 4, request: request, expected: "UINT32 serial")
            let serial = UInt32(bytes[0]) << 24 | UInt32(bytes[1]) << 16 | UInt32(bytes[2]) << 8 | UInt32(bytes[3])
            return DecodedValue(text: "\(serial)")

        default:
            throw ProtocolError.commandNotAllowed(vendor: request.vendor, command: request.command)
        }
    }

    public static func interpretNotification(_ pdu: GaiaPDU) throws -> NotificationInterpretation {
        guard pdu.packetType == .notification else {
            return .unknown
        }

        let id = GaiaCommandID(vendor: pdu.vendor, command: pdu.command)
        if CommandCatalog.logOnlyNotifications.contains(id) {
            return .logOnly(describeLogOnlyNotification(pdu))
        }

        if pdu.vendor == GaiaVendor.sennheiser && pdu.command == 0x1082 {
            let gains = try decodeEQGainNotification(pdu.payload)
            let updates = gains.enumerated().map { band, value in
                let db = Double(value) / 10.0
                return NotificationRowUpdate(
                    vendor: pdu.vendor,
                    command: 0x1002,
                    payload: Data([UInt8(band)]),
                    responsePayload: Data([UInt8(bitPattern: value)]),
                    decoded: DecodedValue(text: String(format: "%.1f dB (%d cB)", db, value)),
                    rawHex: Hex.string(Data([UInt8(bitPattern: value)]))
                )
            }
            return .updates(updates)
        }

        guard let request = CommandCatalog.readRequest(matchingNotification: pdu) else {
            return .unknown
        }
        let decoded = try decode(request: request, payload: pdu.payload)
        return .updates([
            NotificationRowUpdate(
                vendor: request.vendor,
                command: request.command,
                payload: request.payload,
                responsePayload: pdu.payload,
                decoded: decoded,
                rawHex: Hex.string(pdu.payload)
            ),
        ])
    }

    public static func decodeEQGainNotification(_ payload: Data) throws -> [Int8] {
        let request = CommandCatalog.read("EQ gain notification", command: 0x1002)
        let bytes = try exact(payload, count: 5, request: request, expected: "5 INT8 EQ gains in centibel")
        return try bytes.map { byte in
            let value = Int8(bitPattern: byte)
            guard (-60...60).contains(value) else {
                throw unexpected(request, expected: "EQ gain -60...60 centibel", payload: payload)
            }
            return value
        }
    }

    private static func describeLogOnlyNotification(_ pdu: GaiaPDU) -> String {
        switch pdu.command {
        case 0x168A:
            if pdu.payload.count >= 2 {
                return "MMI activity button \(pdu.payload[pdu.payload.startIndex]) pattern \(pdu.payload[pdu.payload.startIndex + 1])"
            }
            return "MMI activity"
        case 0x148C:
            return "Paired-device connection refresh"
        case 0x2088:
            return "Personalization timeout"
        default:
            return "Notification \(GaiaCommandID(vendor: pdu.vendor, command: pdu.command).label)"
        }
    }

    public static func decodeFirmware(_ payload: Data, request: ReadRequest) throws -> FirmwareVersion {
        let bytes = try exact(payload, count: 6, request: request, expected: "UINT16 major, minor, patch")
        return FirmwareVersion(major: u16(bytes, 0), minor: u16(bytes, 2), patch: u16(bytes, 4))
    }

    public static func decodeString(_ payload: Data, request: ReadRequest) throws -> String {
        guard !payload.isEmpty else {
            throw unexpected(request, expected: "non-empty STRING", payload: payload)
        }

        if let utf8 = utf8UntilNUL(payload), !utf8.isEmpty {
            return utf8
        }
        if looksLikeUTF16BE(payload), let utf16 = utf16BE(payload), !utf16.isEmpty {
            return utf16
        }
        throw unexpected(request, expected: "UTF-8/ASCII to NUL, or UTF-16 BE", payload: payload)
    }

    private static func decodeSupportedFeatures(_ payload: Data, request: ReadRequest) throws -> DecodedValue {
        guard payload.count >= 1, (payload.count - 1) % 2 == 0 else {
            throw unexpected(request, expected: "moredata + feature/version pairs", payload: payload)
        }
        let more = payload[payload.startIndex]
        guard more <= 1 else {
            throw unexpected(request, expected: "moredata 0 or 1", payload: payload)
        }
        var pairs: [String] = []
        var index = payload.startIndex + 1
        while index < payload.endIndex {
            pairs.append("\(payload[index]):\(payload[index + 1])")
            index += 2
        }
        return DecodedValue(
            text: "more=\(more) [\(pairs.joined(separator: ", "))]",
            extras: ["moredata": "\(more)"]
        )
    }

    public static func decodeBatteryLevels(_ payload: Data, request: ReadRequest) throws -> BatteryLevels {
        guard (1...3).contains(payload.count) else {
            throw unexpected(request, expected: "1...3 UINT8 battery values", payload: payload)
        }
        for value in payload where value > 100 && value != 255 {
            throw unexpected(request, expected: "battery 0...100 or 255", payload: payload)
        }
        let values = Array(payload)
        return BatteryLevels(
            left: percent(values[0]),
            right: values.count > 1 ? percent(values[1]) : nil,
            caseLevel: values.count > 2 ? percent(values[2]) : nil,
            reportedCount: values.count
        )
    }

    public static func decodeANCEnabled(_ payload: Data, request: ReadRequest) throws -> Bool {
        switch try uint8(payload, request: request) {
        case 0: return false
        case 1: return true
        default:
            throw unexpected(request, expected: "0 or 1", payload: payload)
        }
    }

    public static func decodeTransparentHearingEnabled(_ payload: Data, request: ReadRequest) throws -> Bool {
        switch try uint8(payload, request: request) {
        case 0: return false
        case 1: return true
        default:
            throw unexpected(request, expected: "0 or 1", payload: payload)
        }
    }

    public static func decodeANCModes(_ payload: Data, request: ReadRequest) throws -> ANCModeTable {
        let bytes = try exact(payload, count: 6, request: request, expected: "6-byte ANC mode table")
        guard bytes[0] == 1, bytes[2] == 2, bytes[4] == 3 else {
            throw unexpected(request, expected: "mode ids 1, 2, 3", payload: payload)
        }
        guard (0...2).contains(bytes[1]), (0...1).contains(bytes[3]), (0...1).contains(bytes[5]) else {
            throw unexpected(request, expected: "anti-wind 0...2, comfort 0/1, adaptive 0/1", payload: payload)
        }
        return ANCModeTable(antiWind: bytes[1], comfort: bytes[3], adaptive: bytes[5])
    }

    private static func percent(_ value: UInt8) -> Int? {
        value == 255 ? nil : Int(value)
    }

    private static func decodePromptVersions(_ payload: Data, request: ReadRequest) throws -> DecodedValue {
        guard !payload.isEmpty, payload.count % 5 == 0 else {
            throw unexpected(request, expected: "repeating 5-byte language version records", payload: payload)
        }
        var parts: [String] = []
        var index = payload.startIndex
        while index < payload.endIndex {
            let active = payload[index]
            guard active <= 1 else {
                throw unexpected(request, expected: "active flag 0 or 1", payload: payload)
            }
            let language = payload[index + 1]
            guard languageLabel(language) != nil else {
                throw unexpected(request, expected: "language id 0...7", payload: payload)
            }
            parts.append("\(languageLabel(language)!) \(payload[index + 2]).\(payload[index + 3]).\(payload[index + 4])\(active == 1 ? " active" : "")")
            index += 5
        }
        return DecodedValue(text: parts.joined(separator: ", "))
    }

    private static func decodeEQConfig(_ payload: Data, request: ReadRequest) throws -> DecodedValue {
        let bytes = try exact(payload, count: 5, request: request, expected: "bands, min, max, selectablePreset, userPresets")
        guard bytes[0] == 5 else {
            throw unexpected(request, expected: "5 EQ bands", payload: payload)
        }
        let minGain = Int8(bitPattern: bytes[1])
        let maxGain = Int8(bitPattern: bytes[2])
        let centibel = minGain == -60 && maxGain == 60
        let decibel = minGain == -6 && maxGain == 6
        guard centibel || decibel else {
            throw unexpected(request, expected: "min/max ±60 centibel or ±6 dB", payload: payload)
        }
        let unit = centibel ? "cB" : "dB"
        return DecodedValue(text: "\(bytes[0]) bands, \(minGain)...\(maxGain) \(unit), presets \(bytes[3])/\(bytes[4])")
    }

    private static func decodePairedInfo(_ payload: Data, request: ReadRequest) throws -> DecodedValue {
        guard payload.count >= 4 else {
            throw unexpected(request, expected: "index, priority, status, STRING name", payload: payload)
        }
        guard payload[payload.startIndex] == request.payload.first else {
            throw unexpected(request, expected: "matching device index", payload: payload)
        }
        let name = try decodeString(Data(payload.dropFirst(3)), request: request)
        return DecodedValue(text: "index \(payload[payload.startIndex]), priority \(payload[payload.startIndex + 1]), status \(payload[payload.startIndex + 2]), \(name)")
    }

    private static func decodeAuracastSourceIDs(_ payload: Data, request: ReadRequest) throws -> DecodedValue {
        guard let count = payload.first else {
            throw unexpected(request, expected: "count + source ids", payload: payload)
        }
        let ids = Array(payload.dropFirst())
        guard ids.count == Int(count) else {
            throw unexpected(request, expected: "source id count matching remaining bytes", payload: payload)
        }
        return DecodedValue(
            text: ids.isEmpty ? "none" : ids.map(String.init).joined(separator: ", "),
            extras: ["ids": ids.map(String.init).joined(separator: ",")]
        )
    }

    private static func decodeAuracastReceiveState(_ payload: Data, request: ReadRequest) throws -> DecodedValue {
        guard payload.count >= 16 else {
            throw unexpected(request, expected: "Auracast receive-state prefix of at least 16 bytes", payload: payload)
        }
        let bytes = Array(payload)
        guard bytes[0] == request.payload.first else {
            throw unexpected(request, expected: "matching source id", payload: payload)
        }
        let subgroups = Int(bytes[15])
        var offset = 16
        for _ in 0..<subgroups {
            guard payload.count >= offset + 5 else {
                throw unexpected(request, expected: "BISSync + metadata length for each subgroup", payload: payload)
            }
            let metadataLength = Int(bytes[offset + 4])
            offset += 5 + metadataLength
            guard payload.count >= offset else {
                throw unexpected(request, expected: "metadata bytes for each subgroup", payload: payload)
            }
        }
        guard payload.count == offset else {
            throw unexpected(request, expected: "no trailing bytes after receive state", payload: payload)
        }
        let address = bytes[2...7].map { String(format: "%02X", $0) }.joined(separator: ":")
        return DecodedValue(text: "id \(bytes[0]), addr \(address), PA \(bytes[12]), enc \(bytes[13]), subgroups \(subgroups)")
    }

    private static func exact(_ payload: Data, count: Int, request: ReadRequest, expected: String) throws -> [UInt8] {
        guard payload.count == count else {
            throw unexpected(request, expected: expected, payload: payload)
        }
        return Array(payload)
    }

    private static func uint8(_ payload: Data, request: ReadRequest) throws -> UInt8 {
        try exact(payload, count: 1, request: request, expected: "UINT8")[0]
    }

    private static func int8(_ payload: Data, request: ReadRequest) throws -> Int8 {
        Int8(bitPattern: try uint8(payload, request: request))
    }

    private static func onOff(_ payload: Data, request: ReadRequest) throws -> String {
        switch try uint8(payload, request: request) {
        case 0: return "off"
        case 1: return "on"
        default:
            throw unexpected(request, expected: "0 or 1", payload: payload)
        }
    }

    private static func real32Array(_ payload: Data, count: Int, request: ReadRequest) throws -> [Float] {
        let bytes = try exact(payload, count: count * 4, request: request, expected: "\(count) REAL32 values")
        return (0..<count).map { index in
            let start = index * 4
            let bits = UInt32(bytes[start]) << 24 | UInt32(bytes[start + 1]) << 16 | UInt32(bytes[start + 2]) << 8 | UInt32(bytes[start + 3])
            return Float(bitPattern: bits)
        }
    }

    private static func u16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) << 8 | UInt16(bytes[offset + 1])
    }

    private static func unexpected(_ request: ReadRequest, expected: String, payload: Data) -> ProtocolError {
        .unexpectedPayload(command: request.commandLabel, expected: expected, raw: payload)
    }

    private static func utf8UntilNUL(_ payload: Data) -> String? {
        let end = payload.firstIndex(of: 0) ?? payload.endIndex
        let slice = payload[payload.startIndex..<end]
        guard !slice.isEmpty, let text = String(data: Data(slice), encoding: .utf8) else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func looksLikeUTF16BE(_ payload: Data) -> Bool {
        if payload.first == 0 { return true }
        if payload.count >= 4 {
            let bytes = Array(payload.prefix(4))
            return bytes[0] == 0 && bytes[2] == 0
        }
        return false
    }

    private static func utf16BE(_ payload: Data) -> String? {
        var data = payload
        if data.count % 2 == 1, data.last == 0 {
            data.removeLast()
        }
        guard data.count % 2 == 0 else { return nil }
        guard let text = String(data: data, encoding: .utf16BigEndian) else { return nil }
        let trimmed = text.trimmingCharacters(in: CharacterSet(charactersIn: "\0").union(.whitespacesAndNewlines))
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func chargingLabel(_ value: UInt8, request: ReadRequest, payload: Data) throws -> String {
        switch value {
        case 0: return "disconnected"
        case 1: return "charging"
        case 2: return "complete"
        default:
            throw unexpected(request, expected: "charging 0/1/2", payload: payload)
        }
    }

    private static func physicalLabel(_ value: UInt8, request: ReadRequest, payload: Data) throws -> String {
        switch value {
        case 0: return "unknown"
        case 1: return "in case"
        case 2: return "not on head"
        case 3: return "on head"
        default:
            throw unexpected(request, expected: "physical state 0...3", payload: payload)
        }
    }

    private static func codecLabel(_ value: UInt8) -> String? {
        switch value {
        case 0: return "SBC"
        case 1: return "AAC"
        case 2: return "aptX"
        case 3: return "aptX-LL"
        case 4: return "MP3"
        case 5: return "aptX-HD"
        case 6: return "Faststream"
        case 7: return "LHDC"
        case 8: return "aptX Adaptive"
        case 9: return "aptX Lossless"
        case 10: return "LC3"
        case 255: return "idle"
        default: return nil
        }
    }

    private static func languageLabel(_ value: UInt8) -> String? {
        switch value {
        case 0: return "English"
        case 1: return "German"
        case 2: return "French"
        case 3: return "Spanish"
        case 4: return "Chinese"
        case 5: return "Japanese"
        case 6: return "Russian"
        case 7: return "Korean"
        default: return nil
        }
    }

    private static func batteryTypeLabel(_ value: UInt8) -> String? {
        switch value {
        case 0: return "MIC_POWER"
        case 1: return "VDL"
        case 2: return "VARTA"
        case 3: return "SYNERGY"
        case 4: return "GP"
        case 5: return "MBT"
        case 255: return "unknown"
        default: return nil
        }
    }

    private static func mmiFunctionLabel(_ value: UInt8) -> String {
        switch value {
        case 0: return "none"
        case 1: return "play/pause"
        case 2: return "next"
        case 3: return "previous"
        case 4: return "volume up"
        case 5: return "volume down"
        case 6: return "transparent hearing"
        case 7: return "voice assistant"
        case 0x80: return "accept call"
        case 0x81: return "reject call"
        default: return String(format: "0x%02X", value)
        }
    }

    private static func assistantLabel(_ value: UInt8) -> String {
        switch value {
        case 0: return "none"
        case 2: return "Google"
        case 3: return "Amazon"
        default: return "assistant \(value)"
        }
    }
}
