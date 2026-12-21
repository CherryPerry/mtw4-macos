import XCTest
@testable import MTW4Core

final class ProtocolTests: XCTestCase {
    func testBatteryGetFrameMatchesProtocolNotes() throws {
        let pdu = GaiaPDU(vendor: 0x0495, command: 0x0603, payload: Data())
        let frame = try GaiaFraming.encode(pdu)
        XCTAssertEqual(Array(frame), [0xFF, 0x03, 0x00, 0x00, 0x04, 0x95, 0x06, 0x03])
    }

    func testDeframerAcceptsSplitReads() throws {
        let deframer = GaiaDeframer()
        let first = try deframer.push(Data([0xFF, 0x03, 0x00, 0x03, 0x04]))
        XCTAssertTrue(first.isEmpty)
        let second = try deframer.push(Data([0x95, 0x07, 0x03, 0x50, 0x4B, 0x62]))
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second[0].vendor, 0x0495)
        XCTAssertEqual(second[0].command, 0x0703)
        XCTAssertEqual(Array(second[0].payload), [0x50, 0x4B, 0x62])
    }

    func testDeframerRejectsChecksumFlag() {
        let deframer = GaiaDeframer()
        XCTAssertThrowsError(try deframer.push(Data([0xFF, 0x03, 0x01, 0x00, 0x04, 0x95, 0x07, 0x03, 0x00])))
    }

    func testFirmwareCompareAndGate() {
        XCTAssertLessThan(
            FirmwareVersion(major: 5, minor: 13, patch: 0),
            FirmwareVersion.minimumSupported
        )
        XCTAssertFalse(
            FirmwareVersion(major: 5, minor: 13, patch: 1) < FirmwareVersion.minimumSupported
        )
        XCTAssertFalse(
            FirmwareVersion(major: 5, minor: 22, patch: 1) < FirmwareVersion.minimumSupported
        )
    }

    func testBatteryDecoderAcceptsUnknownSentinel() throws {
        let request = CommandCatalog.read("Battery", command: 0x0603)
        let decoded = try Decoders.decode(request: request, payload: Data([80, 255, 90]))
        XCTAssertEqual(decoded.text, "L 80% / R unknown / Case 90%")
        let levels = try Decoders.decodeBatteryLevels(Data([80, 255, 90]), request: request)
        XCTAssertEqual(levels.left, 80)
        XCTAssertNil(levels.right)
        XCTAssertEqual(levels.caseLevel, 90)
    }

    func testBatteryDecoderRejectsOutOfRange() {
        let request = CommandCatalog.read("Battery", command: 0x0603)
        XCTAssertThrowsError(try Decoders.decode(request: request, payload: Data([101, 10, 10])))
    }

    func testBatteryTypesAcceptUnknownSentinel() throws {
        let request = CommandCatalog.read("Battery types", command: 0x060E)
        let decoded = try Decoders.decode(request: request, payload: Data([0x05, 0xFF]))
        XCTAssertEqual(decoded.text, "MBT, unknown")
        XCTAssertThrowsError(try Decoders.decode(request: request, payload: Data([0x06])))
    }

    func testANCModesRequireExactTable() throws {
        let request = CommandCatalog.read("ANC modes", command: 0x1A01)
        let decoded = try Decoders.decode(request: request, payload: Data([1, 0, 2, 0, 3, 1]))
        XCTAssertEqual(decoded.text, "anti-wind 0, comfort 0, adaptive 1")
        XCTAssertThrowsError(try Decoders.decode(request: request, payload: Data([1, 0, 2, 0])))
    }

    func testNoiseControlModeMapping() {
        let ancWithAntiWind = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: true,
            ancModes: ANCModeTable(antiWind: 1, comfort: 0, adaptive: 0),
            transparentHearingEnabled: false
        )
        XCTAssertEqual(ancWithAntiWind.noiseControlMode, .anc)
        XCTAssertTrue(ancWithAntiWind.antiWindEnabled)

        let transparency = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: true,
            ancModes: ANCModeTable(antiWind: 0, comfort: 0, adaptive: 1),
            transparentHearingEnabled: true
        )
        XCTAssertEqual(transparency.noiseControlMode, .transparency)
        XCTAssertFalse(transparency.antiWindEnabled)

        let off = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: false,
            ancModes: ANCModeTable(antiWind: 1, comfort: 0, adaptive: 0),
            transparentHearingEnabled: false
        )
        XCTAssertEqual(off.noiseControlMode, .off)
        XCTAssertTrue(off.antiWindEnabled)
    }

    func testDeviceStatusAppliesNotificationsAndOptimisticModes() throws {
        let start = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: false,
            ancModes: ANCModeTable(antiWind: 0, comfort: 0, adaptive: 0),
            transparentHearingEnabled: false
        )

        let battery = try start.applyingNotification(
            GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x0683, payload: Data([70, 71, 72]))
        )
        XCTAssertEqual(battery?.battery.left, 70)

        let anc = try XCTUnwrap(
            start.applying(noiseControl: .anc).applyingNotification(
                GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1A81, payload: Data([0x01, 0x01, 0x02, 0x00, 0x03, 0x00]))
            )
        )
        XCTAssertEqual(anc.noiseControlMode, .anc)
        XCTAssertEqual(anc.antiWindEnabled, true)

        let transparency = start.applying(noiseControl: .transparency)
        XCTAssertEqual(transparency.noiseControlMode, .transparency)

        let ignoredMix = try transparency.applyingNotification(
            GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1A83, payload: Data([0x64]))
        )
        XCTAssertNil(ignoredMix)

        let hearing = try start.applyingNotification(
            GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1885, payload: Data([0x01]))
        )
        XCTAssertEqual(hearing?.noiseControlMode, .transparency)
    }

    func testModelIDRequiresMTW4() throws {
        let request = CommandCatalog.read("Model ID", command: 0x1206)
        let decoded = try Decoders.decode(request: request, payload: Data("MTW4 Graphite".utf8) + Data([0x00]))
        XCTAssertEqual(decoded.text, "MTW4 Graphite")
        XCTAssertThrowsError(try Decoders.decode(request: request, payload: Data("MOMENTUM 4".utf8)))
    }

    func testCatalogReadsPowerOffTimerOnly() {
        let timerReads = CommandCatalog.staticReadsAfterGate().filter { $0.command == 0x0601 }
        XCTAssertEqual(timerReads.map(\.payload), [Data([0x00])])
    }

    func testCatalogReadsTW4MMIGesturesOnly() {
        let mmiReads = CommandCatalog.staticReadsAfterGate().filter { $0.command == 0x1601 }
        XCTAssertEqual(
            mmiReads.map(\.payload),
            [
                Data([0, 1]), Data([0, 2]), Data([0, 3]), Data([0, 4]),
                Data([1, 1]), Data([1, 2]), Data([1, 3]), Data([1, 4]),
            ]
        )
    }

    func testCatalogSkipsQualcommVoiceUIReads() {
        let voiceReads = CommandCatalog.staticReadsAfterGate().filter {
            $0.vendor == GaiaVendor.qualcomm && ($0.command == 0x0600 || $0.command == 0x0602)
        }
        XCTAssertTrue(voiceReads.isEmpty)
    }

    func testStatusReadsStayOnAllowlist() throws {
        for request in CommandCatalog.statusReads {
            XCTAssertNoThrow(try CommandCatalog.assertReadable(request))
        }
        XCTAssertEqual(
            CommandCatalog.statusReads.map(\.command),
            [0x0603, 0x1A05, 0x1A01, 0x1805]
        )
    }

    func testPreferredTW4FavorsConnectedDevice() {
        let paired = PairedBluetoothDevice(
            id: "paired",
            name: "MOMENTUM TW 4",
            address: "00:11:22:33:44:55",
            isConnected: false,
            looksLikeTW4: true
        )
        let connected = PairedBluetoothDevice(
            id: "connected",
            name: "MOMENTUM TW 4",
            address: "AA:BB:CC:DD:EE:FF",
            isConnected: true,
            looksLikeTW4: true
        )
        let other = PairedBluetoothDevice(
            id: "other",
            name: "Keyboard",
            address: "12:34:56:78:9A:BC",
            isConnected: true,
            looksLikeTW4: false
        )

        XCTAssertEqual(PairedDevices.connectedTW4(in: [other, paired, connected])?.address, connected.address)
        XCTAssertNil(PairedDevices.connectedTW4(in: [other, paired]))
        XCTAssertEqual(PairedDevices.preferredTW4(in: [other, paired, connected])?.address, connected.address)
        XCTAssertEqual(PairedDevices.preferredTW4(in: [other, paired])?.address, paired.address)
        XCTAssertNil(PairedDevices.preferredTW4(in: [other]))
        XCTAssertTrue(PairedDevices.looksLikeTW4(name: "MOMENTUM TW 4"))
        XCTAssertFalse(PairedDevices.looksLikeTW4(name: "Keyboard"))
    }

    func testBluetoothAudioLinkCountsAsConnected() {
        XCTAssertEqual(PairedDevices.normalizeAddress("80:c3:ba:64:9a:03"), "80-C3-BA-64-9A-03")
        XCTAssertEqual(PairedDevices.addressFromAudioUID("80-C3-BA-64-9A-03:output"), "80-C3-BA-64-9A-03")
        XCTAssertEqual(PairedDevices.addressFromAudioUID("80-C3-BA-64-9A-03:input"), "80-C3-BA-64-9A-03")
        XCTAssertNil(PairedDevices.addressFromAudioUID("BuiltInSpeakerDevice"))

        let audio = Set(["80-C3-BA-64-9A-03"])
        XCTAssertTrue(
            PairedDevices.linkIsConnected(
                ioConnected: false,
                address: "80-c3-ba-64-9a-03",
                audioAddresses: audio
            )
        )
        XCTAssertTrue(
            PairedDevices.linkIsConnected(
                ioConnected: true,
                address: "68-fe-f7-4b-36-d7",
                audioAddresses: []
            )
        )
        XCTAssertFalse(
            PairedDevices.linkIsConnected(
                ioConnected: false,
                address: "80-c3-ba-64-9a-03",
                audioAddresses: []
            )
        )
    }

    func testPlantedLogTreeReceivesEntries() {
        final class RecordingTree: LogTree {
            var entries: [AppLogEntry] = []
            func log(_ entry: AppLogEntry) {
                entries.append(entry)
            }
        }

        let tree = RecordingTree()
        AppLog.plant(tree)
        AppLog.info("hello")
        AppLog.error("boom")

        XCTAssertEqual(tree.entries.map(\.kind), [.info, .error])
        XCTAssertEqual(tree.entries.map(\.message), ["hello", "boom"])
    }

    func testWritesStayDisabled() {
        XCTAssertThrowsError(try CommandCatalog.write("ANC status", command: 0x1A04, payload: Data([0x01])))
        XCTAssertThrowsError(
            try CommandCatalog.assertReadable(
                CommandCatalog.read("Register notification", command: 0x0007, payload: Data([0x03]))
            )
        )
    }

    func testRegisterNotificationUsesCallerFeature() throws {
        let battery = CommandCatalog.registerNotification(feature: NotificationFeature.battery)
        XCTAssertEqual(battery.vendor, GaiaVendor.sennheiser)
        XCTAssertEqual(battery.command, 0x0007)
        XCTAssertEqual(Array(battery.payload), [NotificationFeature.battery])
        XCTAssertNoThrow(try CommandCatalog.assertRegistrable(battery))
        XCTAssertNoThrow(try CommandCatalog.assertSendable(battery))

        let subset = CommandCatalog.registerNotifications(NotificationFeature.statusSubset)
        XCTAssertEqual(subset.map(\.payload), [Data([3]), Data([13]), Data([12])])
        for request in subset {
            XCTAssertNoThrow(try CommandCatalog.assertSendable(request))
        }

        XCTAssertEqual(
            CommandCatalog.registerNotifications(NotificationFeature.debugCatalog).map { $0.payload.first },
            NotificationFeature.debugCatalog
        )
        XCTAssertThrowsError(
            try CommandCatalog.assertRegistrable(
                CommandCatalog.read("Qualcomm register", vendor: GaiaVendor.qualcomm, command: 0x0007, payload: Data([0x00]))
            )
        )
    }

    func testNotificationIDMapsToGetCommand() throws {
        let pdu = GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1A85, payload: Data([0x01]))
        XCTAssertEqual(pdu.packetType, .notification)
        XCTAssertEqual(pdu.command & ~GaiaPacketType.notification.rawValue, 0x1A05)
        let interpreted = try Decoders.interpretNotification(pdu)
        guard case .updates(let updates) = interpreted else {
            return XCTFail("Expected ANC status notification to update a row")
        }
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(updates[0].command, 0x1A05)
        XCTAssertEqual(updates[0].decoded.text, "on")

        let mix = GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1A83, payload: Data([0x64]))
        let mixInterpreted = try Decoders.interpretNotification(mix)
        guard case .updates(let mixUpdates) = mixInterpreted else {
            return XCTFail("Expected ANC transparency mix notification to update a row")
        }
        XCTAssertEqual(mixUpdates.count, 1)
        XCTAssertEqual(mixUpdates[0].command, 0x1A03)
        XCTAssertEqual(mixUpdates[0].decoded.text, "100")
        XCTAssertThrowsError(
            try Decoders.decode(
                request: CommandCatalog.ancTransparencyMixRead,
                payload: Data([101])
            )
        )
    }

    func testEQGainNotificationDecodesFiveBands() throws {
        let payload = Data([0x00, 0x0A, 0xF6, 0x14, 0xEC])
        let gains = try Decoders.decodeEQGainNotification(payload)
        XCTAssertEqual(gains, [0, 10, -10, 20, -20])

        let pdu = GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1082, payload: payload)
        let interpreted = try Decoders.interpretNotification(pdu)
        guard case .updates(let updates) = interpreted else {
            return XCTFail("Expected EQ gain notification to update band rows")
        }
        XCTAssertEqual(updates.map(\.payload), [Data([0]), Data([1]), Data([2]), Data([3]), Data([4])])
        XCTAssertEqual(updates[1].decoded.text, "1.0 dB (10 cB)")
        XCTAssertThrowsError(try Decoders.decodeEQGainNotification(Data([0x00, 0x0A])))
    }

    func testDiscreteWriteAllowlistAndPayloads() throws {
        let ancOn = try CommandCatalog.writeRequest(
            for: CommandCatalog.ancStatusRead,
            choice: WriteChoice(id: "on", label: "on", payload: Data([0x01]))
        )
        XCTAssertEqual(ancOn.command, 0x1A04)
        XCTAssertEqual(Array(ancOn.payload), [0x01])
        XCTAssertNoThrow(try CommandCatalog.assertWritable(ancOn))

        let audio = try CommandCatalog.writeRequest(
            for: CommandCatalog.read("Audio mode", command: 0x0804, writable: true, writeCommand: 0x0803),
            choice: WriteChoice(id: "speech", label: "Speech", payload: Data([0x00, 0x02]))
        )
        XCTAssertEqual(audio.command, 0x0803)
        XCTAssertEqual(Array(audio.payload), [0x00, 0x02])

        let antiWind = try CommandCatalog.writeRequest(
            for: CommandCatalog.ancModesRead,
            choice: WriteChoice(id: "anti-wind-on", label: "anti-wind on", payload: Data([0x01, 0x01]))
        )
        XCTAssertEqual(antiWind.command, 0x1A00)
        XCTAssertEqual(Array(antiWind.payload), [0x01, 0x01])

        XCTAssertTrue(CommandCatalog.discreteWriteChoices(for: CommandCatalog.read("Transparent Hearing level", command: 0x1803, writable: true, writeCommand: 0x1802)).isEmpty)
        XCTAssertTrue(CommandCatalog.discreteWriteChoices(for: CommandCatalog.read("EQ band 0", command: 0x1002, payload: Data([0x00]), writable: true, writeCommand: 0x1001)).isEmpty)
        XCTAssertTrue(
            CommandCatalog.discreteWriteChoices(
                for: CommandCatalog.read("MMI right single tap", command: 0x1601, payload: Data([0x00, 0x01]), writable: true, writeCommand: 0x1600)
            ).isEmpty
        )

        XCTAssertThrowsError(
            try CommandCatalog.assertWritable(
                WriteRequest(name: "MMI", vendor: GaiaVendor.sennheiser, command: 0x1600, payload: Data([0x00, 0x01, 0x01]), timeout: 6)
            )
        )
        XCTAssertThrowsError(
            try CommandCatalog.assertWritable(
                WriteRequest(name: "TH level", vendor: GaiaVendor.sennheiser, command: 0x1802, payload: Data([50]), timeout: 6)
            )
        )
        XCTAssertThrowsError(
            try CommandCatalog.assertWritable(
                WriteRequest(name: "ANC status", vendor: GaiaVendor.sennheiser, command: 0x1A04, payload: Data([0x02]), timeout: 6)
            )
        )
        XCTAssertThrowsError(try CommandCatalog.write("ANC status", command: 0x1A04, payload: Data([0x01])))
    }

    func testNoiseControlWriteSequence() throws {
        let offStatus = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: false,
            ancModes: ANCModeTable(antiWind: 0, comfort: 0, adaptive: 0),
            transparentHearingEnabled: false
        )
        let ancStatus = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: true,
            ancModes: ANCModeTable(antiWind: 1, comfort: 0, adaptive: 0),
            transparentHearingEnabled: false
        )
        let transparencyStatus = DeviceStatus(
            battery: BatteryLevels(left: 80, right: 80, caseLevel: 90, reportedCount: 3),
            ancEnabled: true,
            ancModes: ANCModeTable(antiWind: 0, comfort: 0, adaptive: 0),
            transparentHearingEnabled: true
        )

        let off = try CommandCatalog.noiseControlWrites(.off, from: ancStatus)
        XCTAssertEqual(off.map(\.command), [0x1A04, 0x1804])
        XCTAssertEqual(off.map { Array($0.payload) }, [[0x00], [0x00]])

        let ancFromOff = try CommandCatalog.noiseControlWrites(.anc, from: offStatus)
        XCTAssertEqual(ancFromOff.map(\.command), [0x1A04])
        XCTAssertEqual(ancFromOff.map { Array($0.payload) }, [[0x01]])

        let ancFromTransparency = try CommandCatalog.noiseControlWrites(.anc, from: transparencyStatus)
        XCTAssertEqual(ancFromTransparency.map(\.command), [0x1804, 0x1A04])
        XCTAssertEqual(ancFromTransparency.map { Array($0.payload) }, [[0x00], [0x01]])

        let transparency = try CommandCatalog.noiseControlWrites(.transparency, from: ancStatus)
        XCTAssertEqual(transparency.map(\.command), [0x1804])
        XCTAssertEqual(transparency.map { Array($0.payload) }, [[0x01]])

        let antiWindOn = try CommandCatalog.antiWindWrite(enabled: true)
        XCTAssertEqual(antiWindOn.command, 0x1A00)
        XCTAssertEqual(Array(antiWindOn.payload), [0x01, 0x01])

        let antiWindOff = try CommandCatalog.antiWindWrite(enabled: false)
        XCTAssertEqual(antiWindOff.command, 0x1A00)
        XCTAssertEqual(Array(antiWindOff.payload), [0x01, 0x00])

        for write in off + ancFromOff + ancFromTransparency + transparency + [antiWindOn, antiWindOff] {
            XCTAssertNoThrow(try CommandCatalog.assertWritable(write))
        }
        XCTAssertTrue(CommandCatalog.staticReadsAfterGate().contains(where: { $0.command == 0x1A03 }))
        XCTAssertFalse(CommandCatalog.ancTransparencyMixRead.writable)
    }

    func testSelectedWriteIDUsesResponsePayload() {
        XCTAssertEqual(
            CommandCatalog.selectedWriteID(for: CommandCatalog.ancStatusRead, payload: Data([0x01])),
            "on"
        )
        XCTAssertEqual(
            CommandCatalog.selectedWriteID(
                for: CommandCatalog.ancModesRead,
                payload: Data([0x01, 0x01, 0x02, 0x00, 0x03, 0x00])
            ),
            "anti-wind-on"
        )
        let audioMode = CommandCatalog.read("Audio mode", command: 0x0804, writable: true, writeCommand: 0x0803)
        XCTAssertEqual(
            CommandCatalog.selectedWriteID(for: audioMode, payload: Data([0x00, 0x01])),
            "user-eq"
        )
        let bass = CommandCatalog.read("Bass boost", command: 0x1009, writable: true, writeCommand: 0x1008)
        XCTAssertEqual(
            CommandCatalog.selectedWriteID(for: bass, payload: Data([0x01])),
            "bass-boost"
        )
    }
}
