import Foundation
import IOBluetooth

public struct AppLogEntry: Identifiable, Equatable {
    public enum Kind: String {
        case info = "INFO"
        case tx = "TX"
        case rx = "RX"
        case error = "ERROR"
    }

    public let id = UUID()
    public var time: Date
    public var kind: Kind
    public var message: String

    public init(time: Date, kind: Kind, message: String) {
        self.time = time
        self.kind = kind
        self.message = message
    }

    public var line: String {
        let stamp = Self.timeFormatter.string(from: time)
        return "\(stamp)  \(kind.rawValue)  \(message)"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()
}

private final class BluetoothThread: Thread {
    private let ready = DispatchSemaphore(value: 0)
    private(set) var runLoop: RunLoop?

    override func main() {
        runLoop = .current
        ready.signal()
        let port = Port()
        RunLoop.current.add(port, forMode: .default)
        while !isCancelled {
            RunLoop.current.run(mode: .default, before: Date.distantFuture)
        }
    }

    func startAndWait() {
        start()
        ready.wait()
    }

    func perform(_ work: @escaping () -> Void) {
        guard let runLoop else {
            work()
            return
        }
        CFRunLoopPerformBlock(runLoop.getCFRunLoop(), CFRunLoopMode.defaultMode.rawValue, work)
        CFRunLoopWakeUp(runLoop.getCFRunLoop())
    }
}

public final class RFCOMMSession: NSObject, IOBluetoothRFCOMMChannelDelegate, IOBluetoothDeviceAsyncCallbacks {
    public static let serviceUUID = "A2129FF3-081B-4C45-8AFE-469D9C4842EC"

    private let thread = BluetoothThread()
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    private var deframer = GaiaDeframer()
    private var pending: PendingRequest?
    private var closedError: ProtocolError?
    private var connectContinuation: CheckedContinuation<Void, Error>?
    private var sdpTimeout: Timer?
    private var sdpPoll: Timer?
    private var sdpQueryStartedAt: Date?
    public var onUnsolicited: ((GaiaPDU) -> Void)?
    public var onClosed: (() -> Void)?

    private struct PendingRequest {
        var vendor: UInt16
        var command: UInt16
        var payload: Data
        var timeout: TimeInterval
        var commandLabel: String
        var continuation: CheckedContinuation<GaiaPDU, Error>
    }

    public override init() {
        super.init()
        thread.name = "mtw4.bluetooth"
        thread.startAndWait()
    }

    public func connect(address: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            thread.perform {
                if self.connectContinuation != nil {
                    continuation.resume(throwing: ProtocolError.transport("A connection attempt is already in progress."))
                    return
                }
                self.connectContinuation = continuation
                self.beginOpenLocked(address: address)
            }
        }
    }

    public func request(_ request: ReadRequest) async throws -> GaiaPDU {
        try CommandCatalog.assertSendable(request)
        return try await send(
            vendor: request.vendor,
            command: request.command,
            payload: request.payload,
            timeout: request.timeout,
            commandLabel: request.commandLabel
        )
    }

    public func write(_ request: WriteRequest) async throws -> GaiaPDU {
        try CommandCatalog.assertWritable(request)
        return try await send(
            vendor: request.vendor,
            command: request.command,
            payload: request.payload,
            timeout: request.timeout,
            commandLabel: request.commandLabel
        )
    }

    private func send(
        vendor: UInt16,
        command: UInt16,
        payload: Data,
        timeout: TimeInterval,
        commandLabel: String
    ) async throws -> GaiaPDU {
        try await withCheckedThrowingContinuation { continuation in
            thread.perform {
                if let closedError = self.closedError {
                    continuation.resume(throwing: closedError)
                    return
                }
                guard self.channel != nil else {
                    continuation.resume(throwing: ProtocolError.transport("RFCOMM channel is not open."))
                    return
                }
                guard self.pending == nil else {
                    continuation.resume(throwing: ProtocolError.transport("A GAIA command is already in flight."))
                    return
                }

                do {
                    let pdu = GaiaPDU(vendor: vendor, command: command, payload: payload)
                    let frame = try GaiaFraming.encode(pdu)
                    self.pending = PendingRequest(
                        vendor: vendor,
                        command: command,
                        payload: payload,
                        timeout: timeout,
                        commandLabel: commandLabel,
                        continuation: continuation
                    )
                    AppLog.tx(Hex.string(frame))
                    try self.writeLocked(frame)
                    self.scheduleTimeout(commandLabel: commandLabel, timeout: timeout)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    public func disconnect() {
        let done = DispatchSemaphore(value: 0)
        thread.perform {
            AppLog.info("Disconnect requested.")
            self.failConnectLocked(ProtocolError.transport("Disconnected."))
            self.disconnectLocked()
            self.closedError = nil
            done.signal()
        }
        done.wait()
    }

    private func beginOpenLocked(address: String) {
        disconnectLocked()
        AppLog.info("Opening device \(address).")

        guard let device = IOBluetoothDevice(addressString: address) else {
            failConnectLocked(ProtocolError.transport("No Bluetooth device for address \(address)."))
            return
        }
        self.device = device
        AppLog.info("Device name=\(device.name ?? "unknown") connected=\(device.isConnected()) paired=\(device.isPaired()).")

        if !device.isConnected() {
            AppLog.info("Classic connection is down; opening baseband connection.")
            let status = device.openConnection()
            AppLog.info("openConnection status=\(status).")
            if status != kIOReturnSuccess {
                failConnectLocked(ProtocolError.transport("Could not open a Classic Bluetooth connection (\(status)). Pair the earbuds first."))
                return
            }
        }

        dumpServicesLocked(device, source: "cached")
        if openGAIAChannelLocked(from: device, missingIsFatal: false) {
            return
        }

        AppLog.info("Cached SDP has no GAIA3 UUID \(Self.serviceUUID). Starting full SDP query.")
        sdpQueryStartedAt = device.getLastServicesUpdate()
        let queryStatus = device.performSDPQuery(self)
        AppLog.info("performSDPQuery status=\(queryStatus).")
        if queryStatus != kIOReturnSuccess {
            failConnectLocked(ProtocolError.transport("SDP query failed to start (\(queryStatus))."))
            return
        }

        sdpTimeout?.invalidate()
        sdpPoll?.invalidate()
        let timeout = Timer(timeInterval: 15, repeats: false) { [weak self] _ in
            self?.thread.perform {
                guard let self, self.connectContinuation != nil else { return }
                AppLog.error("SDP query timed out after 15s.")
                self.failConnectLocked(ProtocolError.transport("SDP query timed out for GAIA3 UUID \(Self.serviceUUID)."))
            }
        }
        let poll = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.thread.perform {
                self?.pollSDPLocked()
            }
        }
        thread.runLoop?.add(timeout, forMode: .default)
        thread.runLoop?.add(poll, forMode: .default)
        sdpTimeout = timeout
        sdpPoll = poll
    }

    private func pollSDPLocked() {
        guard connectContinuation != nil, let device else { return }
        let updated = device.getLastServicesUpdate()
        let services = (device.services as? [IOBluetoothSDPServiceRecord]) ?? []
        let uuid = gaiaUUID()
        if device.getServiceRecord(for: uuid) != nil {
            AppLog.info("SDP cache now contains GAIA3 UUID. lastUpdate=\(String(describing: updated)) services=\(services.count).")
            finishSDPLocked(status: kIOReturnSuccess)
            return
        }
        if let updated, updated != sdpQueryStartedAt, !services.isEmpty {
            AppLog.info("SDP cache updated without GAIA3 UUID. lastUpdate=\(updated) services=\(services.count).")
            finishSDPLocked(status: kIOReturnSuccess)
        }
    }

    private func finishSDPLocked(status: IOReturn) {
        sdpTimeout?.invalidate()
        sdpTimeout = nil
        sdpPoll?.invalidate()
        sdpPoll = nil
        AppLog.info("SDP query complete status=\(status).")

        guard connectContinuation != nil else { return }
        guard let device else {
            failConnectLocked(ProtocolError.transport("SDP finished with no device."))
            return
        }
        if status != kIOReturnSuccess {
            failConnectLocked(ProtocolError.transport("SDP query failed (\(status))."))
            return
        }

        dumpServicesLocked(device, source: "query")
        _ = openGAIAChannelLocked(from: device, missingIsFatal: true)
    }

    @discardableResult
    private func openGAIAChannelLocked(from device: IOBluetoothDevice, missingIsFatal: Bool) -> Bool {
        let uuid = gaiaUUID()
        guard let record = device.getServiceRecord(for: uuid) else {
            if missingIsFatal {
                failConnectLocked(ProtocolError.transport("SDP record for GAIA3 UUID \(Self.serviceUUID) was not found."))
            }
            return false
        }

        var channelID: BluetoothRFCOMMChannelID = 0
        let channelStatus = record.getRFCOMMChannelID(&channelID)
        AppLog.info("GAIA3 service name=\(record.getServiceName() ?? "unknown") RFCOMM status=\(channelStatus) channel=\(channelID).")
        guard channelStatus == kIOReturnSuccess else {
            failConnectLocked(ProtocolError.transport("SDP record has no RFCOMM channel."))
            return false
        }

        var opened: IOBluetoothRFCOMMChannel?
        let openStatus = device.openRFCOMMChannelSync(&opened, withChannelID: channelID, delegate: self)
        AppLog.info("openRFCOMMChannelSync channel=\(channelID) status=\(openStatus).")
        guard openStatus == kIOReturnSuccess, let opened else {
            failConnectLocked(ProtocolError.transport("Could not open RFCOMM channel \(channelID) (\(openStatus))."))
            return false
        }

        channel = opened
        deframer.reset()
        closedError = nil
        AppLog.info("RFCOMM channel \(channelID) is open.")
        succeedConnectLocked()
        return true
    }

    private func gaiaUUID() -> IOBluetoothSDPUUID {
        let uuidBytes: [UInt8] = [0xA2, 0x12, 0x9F, 0xF3, 0x08, 0x1B, 0x4C, 0x45, 0x8A, 0xFE, 0x46, 0x9D, 0x9C, 0x48, 0x42, 0xEC]
        return IOBluetoothSDPUUID(bytes: uuidBytes, length: 16)
    }

    private func dumpServicesLocked(_ device: IOBluetoothDevice, source: String) {
        let services = (device.services as? [IOBluetoothSDPServiceRecord]) ?? []
        AppLog.info("SDP \(source) lastUpdate=\(String(describing: device.getLastServicesUpdate())) records=\(services.count).")
        for (index, record) in services.enumerated() {
            var channelID: BluetoothRFCOMMChannelID = 0
            let channelStatus = record.getRFCOMMChannelID(&channelID)
            let channelText = channelStatus == kIOReturnSuccess ? "\(channelID)" : "none"
            AppLog.info("SDP[\(index)] name=\(record.getServiceName() ?? "unknown") rfcomm=\(channelText)")
        }
    }

    private func succeedConnectLocked() {
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        continuation.resume()
    }

    private func failConnectLocked(_ error: Error) {
        sdpTimeout?.invalidate()
        sdpTimeout = nil
        sdpPoll?.invalidate()
        sdpPoll = nil
        guard let continuation = connectContinuation else { return }
        connectContinuation = nil
        continuation.resume(throwing: error)
    }

    private func disconnectLocked() {
        failPendingLocked(ProtocolError.transport("Disconnected."))
        let closing = channel
        channel = nil
        closing?.close()
        device = nil
        deframer.reset()
    }

    private func writeLocked(_ frame: Data) throws {
        guard let channel else {
            throw ProtocolError.transport("RFCOMM channel is not open.")
        }
        let status = frame.withUnsafeBytes { buffer -> IOReturn in
            guard let base = buffer.baseAddress else { return kIOReturnBadArgument }
            return channel.writeSync(UnsafeMutableRawPointer(mutating: base), length: UInt16(frame.count))
        }
        guard status == kIOReturnSuccess else {
            throw ProtocolError.transport("RFCOMM write failed (\(status)).")
        }
    }

    private func scheduleTimeout(commandLabel: String, timeout: TimeInterval) {
        guard let runLoop = thread.runLoop else { return }
        let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
            self?.timeoutLocked(commandLabel: commandLabel)
        }
        runLoop.add(timer, forMode: .default)
    }

    private func timeoutLocked(commandLabel: String) {
        guard let pending, pending.commandLabel == commandLabel else { return }
        self.pending = nil
        AppLog.error("Timeout waiting for \(commandLabel).")
        pending.continuation.resume(throwing: ProtocolError.timeout(command: commandLabel))
    }

    private func failPendingLocked(_ error: Error) {
        guard let pending else { return }
        self.pending = nil
        pending.continuation.resume(throwing: error)
    }

    private func handleIncomingLocked(_ data: Data) {
        AppLog.info("RFCOMM received \(data.count) byte(s): \(Hex.string(data))")
        do {
            let pdus = try deframer.push(data)
            for pdu in pdus {
                AppLog.rx(Hex.string(pdu.encodeInner()))
                if let pending {
                    let expectedResponse = pending.command | GaiaPacketType.response.rawValue
                    let expectedError = pending.command | GaiaPacketType.error.rawValue
                    if pdu.vendor == pending.vendor && (pdu.command == expectedResponse || pdu.command == expectedError) {
                        self.pending = nil
                        if pdu.command == expectedError {
                            let code = pdu.payload.first ?? 0xFF
                            pending.continuation.resume(throwing: ProtocolError.errorPDU(command: pending.commandLabel, code: code, raw: pdu.payload))
                        } else {
                            pending.continuation.resume(returning: pdu)
                        }
                        continue
                    }
                }
                onUnsolicited?(pdu)
            }
        } catch {
            closedError = error as? ProtocolError ?? ProtocolError.invalidFrame(error.localizedDescription)
            AppLog.error(closedError?.errorDescription ?? error.localizedDescription)
            failPendingLocked(closedError!)
        }
    }

    public func rfcommChannelData(_ rfcommChannel: IOBluetoothRFCOMMChannel!, data dataPointer: UnsafeMutableRawPointer!, length dataLength: Int) {
        let data = Data(bytes: dataPointer, count: dataLength)
        thread.perform {
            self.handleIncomingLocked(data)
        }
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        thread.perform {
            guard self.channel != nil else { return }
            AppLog.error("RFCOMM channel closed.")
            self.channel = nil
            let error = ProtocolError.transport("RFCOMM channel closed.")
            self.closedError = error
            self.failPendingLocked(error)
            self.onClosed?()
        }
    }

    public func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        thread.perform {
            self.finishSDPLocked(status: status)
        }
    }

    public func remoteNameRequestComplete(_ device: IOBluetoothDevice!, status: IOReturn) {}
    public func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {}
}
