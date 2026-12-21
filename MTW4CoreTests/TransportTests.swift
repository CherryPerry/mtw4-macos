import XCTest
@testable import MTW4Core

final class TransportTests: XCTestCase {
    func testAckCancelsTimeoutAndAllowsNextSameLabelCommand() async throws {
        let headset = MemoryHeadset()
        try await headset.connect(address: "00:00:00:00:00:00")
        headset.replies[0x0603] = Data([80, 80, 90])

        let first = try await headset.request(CommandCatalog.batteryRead)
        XCTAssertEqual(Array(first.payload), [80, 80, 90])

        headset.replies[0x0603] = Data([70, 70, 80])
        let second = try await headset.request(CommandCatalog.batteryRead)
        XCTAssertEqual(Array(second.payload), [70, 70, 80])
    }

    func testStaleTimeoutDoesNotFailLaterCommand() async throws {
        let headset = MemoryHeadset()
        try await headset.connect(address: "00:00:00:00:00:00")
        headset.replies[0x0603] = Data([80, 80, 90])

        var request = CommandCatalog.batteryRead
        request.timeout = 0.05
        _ = try await headset.request(request)

        request.timeout = 1
        headset.delayNanoseconds = 80_000_000
        let later = try await headset.request(request)
        XCTAssertEqual(Array(later.payload), [80, 80, 90])
    }

    func testWriteFailureClearsCommandSlot() async throws {
        let headset = MemoryHeadset()
        try await headset.connect(address: "00:00:00:00:00:00")
        headset.failNextWrite = true

        let write = try CommandCatalog.antiWindWrite(enabled: true)
        do {
            _ = try await headset.write(write)
            XCTFail("Expected write failure")
        } catch {
            XCTAssertEqual((error as? ProtocolError), .transport("RFCOMM write failed."))
        }

        headset.replies[0x1A00] = Data()
        let retry = try await headset.write(write)
        XCTAssertEqual(retry.command, 0x1B00)
    }

    func testDropFailsPendingCommandAndNotifiesClosed() async throws {
        let headset = MemoryHeadset()
        try await headset.connect(address: "00:00:00:00:00:00")
        headset.hangNextCommand = true

        let closed = expectation(description: "closed")
        headset.onClosed = { closed.fulfill() }

        async let pending = headset.request(CommandCatalog.batteryRead)
        try await Task.sleep(nanoseconds: 20_000_000)
        headset.drop()

        do {
            _ = try await pending
            XCTFail("Expected drop to fail the pending command")
        } catch {
            XCTAssertEqual((error as? ProtocolError), .transport("RFCOMM channel closed."))
        }
        await fulfillment(of: [closed], timeout: 1)
    }
}
