import XCTest
@testable import MTW4Core

@MainActor
final class SessionTests: XCTestCase {
    func testOpenRunsIdentityGateAndRegistersNotifications() async throws {
        let headset = MemoryHeadset.ready()
        let session = GaiaSession(transport: headset)

        try await session.open(address: "00:11:22:33:44:55", notificationFeatures: NotificationFeature.statusSubset)

        XCTAssertTrue(session.isOpen)
        XCTAssertEqual(
            headset.sent.map(\.command),
            [0x0000, 0x1206, 0x1201, 0x0007, 0x0007, 0x0007]
        )
        XCTAssertEqual(
            headset.sent.suffix(3).map { $0.payload.first },
            NotificationFeature.statusSubset
        )
    }

    func testFirmwareTooOldFailsOpen() async throws {
        let headset = MemoryHeadset.ready()
        headset.replies[0x1201] = Data([0x00, 0x05, 0x00, 0x0D, 0x00, 0x00])
        let session = GaiaSession(transport: headset)

        do {
            try await session.open(address: "00:11:22:33:44:55", notificationFeatures: NotificationFeature.statusSubset)
            XCTFail("Expected firmware gate to fail")
        } catch {
            XCTAssertEqual((error as? ProtocolError), .firmwareTooOld(FirmwareVersion(major: 5, minor: 13, patch: 0)))
        }
        XCTAssertFalse(session.isOpen)
    }

    func testNotificationIsDeliveredAndUnknownPDUFailsClosed() async throws {
        let headset = MemoryHeadset.ready()
        let session = GaiaSession(transport: headset)
        try await session.open(address: "00:11:22:33:44:55", notificationFeatures: NotificationFeature.statusSubset)

        let notified = expectation(description: "notification")
        session.onNotification = { pdu in
            XCTAssertEqual(pdu.command, 0x1A85)
            notified.fulfill()
        }
        headset.emitNotification(command: 0x1A85, payload: Data([0x01]))
        await fulfillment(of: [notified], timeout: 1)

        let closed = expectation(description: "fail closed")
        session.onClosed = { error in
            XCTAssertTrue((error as? ProtocolError)?.errorDescription?.contains("Unsolicited PDU") == true)
            closed.fulfill()
        }
        headset.emit(GaiaPDU(vendor: GaiaVendor.sennheiser, command: 0x1A05, payload: Data([0x01])))
        await fulfillment(of: [closed], timeout: 1)
        XCTAssertFalse(session.isOpen)
    }

    func testDisconnectDropsInFlightGeneration() async throws {
        let headset = MemoryHeadset.ready()
        let session = GaiaSession(transport: headset)
        try await session.open(address: "00:11:22:33:44:55", notificationFeatures: NotificationFeature.statusSubset)

        headset.hangNextCommand = true
        async let pending = session.request(CommandCatalog.batteryRead)
        try await Task.sleep(nanoseconds: 20_000_000)
        session.disconnect()

        do {
            _ = try await pending
            XCTFail("Expected disconnect to fail the in-flight command")
        } catch {
            XCTAssertEqual((error as? ProtocolError), .transport("Disconnected."))
        }
        XCTAssertFalse(session.isOpen)
    }

    func testTransportCloseFailsTheSession() async throws {
        let headset = MemoryHeadset.ready()
        let session = GaiaSession(transport: headset)
        try await session.open(address: "00:11:22:33:44:55", notificationFeatures: NotificationFeature.statusSubset)

        let closed = expectation(description: "closed")
        session.onClosed = { error in
            XCTAssertEqual((error as? ProtocolError), .transport("RFCOMM channel closed."))
            closed.fulfill()
        }
        headset.drop()
        await fulfillment(of: [closed], timeout: 1)
        XCTAssertFalse(session.isOpen)
    }
}

extension MemoryHeadset {
    static func ready() -> MemoryHeadset {
        let headset = MemoryHeadset()
        headset.replies[0x0000] = Data([0x03, 0x00])
        headset.replies[0x1206] = Data("MTW4".utf8) + Data([0x00])
        headset.replies[0x1201] = Data([0x00, 0x05, 0x00, 0x0D, 0x00, 0x01])
        headset.replies[0x0007] = Data()
        headset.replies[0x0603] = Data([80, 80, 90])
        headset.replies[0x1A05] = Data([0x00])
        headset.replies[0x1A01] = Data([0x01, 0x00, 0x02, 0x00, 0x03, 0x00])
        headset.replies[0x1805] = Data([0x00])
        headset.replies[0x1A04] = Data()
        headset.replies[0x1804] = Data()
        headset.replies[0x1A00] = Data()
        return headset
    }
}
