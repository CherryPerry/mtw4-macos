import Combine
import Foundation
import MTW4Core

struct PropertyRow: Identifiable, Equatable {
    var id: String
    var name: String
    var command: String
    var writable: Bool
    var value: String
    var rawHex: String
}

@MainActor
final class DeviceSession: ObservableObject {
    @Published var devices: [PairedBluetoothDevice] = []
    @Published var selectedAddress: String?
    @Published var rows: [PropertyRow] = []
    @Published var log: [AppLogEntry] = []
    @Published var status = "Select a paired MOMENTUM TW 4."
    @Published var errorText: String?
    @Published var isBusy = false
    @Published var isConnected = false

    private let transport = RFCOMMSession()

    init() {
        AppLog.plant(
            CallbackLogTree { [weak self] entry in
                Task { @MainActor in
                    self?.log.append(entry)
                }
            }
        )
        appendLog(.info, "App ready. Select a paired MOMENTUM TW 4 and connect.")
        transport.onUnsolicited = { [weak self] pdu in
            Task { @MainActor in
                await self?.failClosed(
                    ProtocolError.invalidFrame(
                        String(format: "Unsolicited PDU vendor 0x%04X command 0x%04X payload %@", pdu.vendor, pdu.command, Hex.string(pdu.payload))
                    )
                )
            }
        }
        refreshDevices()
    }

    func refreshDevices() {
        devices = PairedDevices.list()
        if selectedAddress == nil {
            selectedAddress = devices.first(where: { $0.looksLikeTW4 && $0.isConnected })?.address
                ?? devices.first(where: \.looksLikeTW4)?.address
                ?? devices.first?.address
        }
        appendLog(.info, "Found \(devices.count) paired device(s).")
        for device in devices {
            appendLog(.info, "Paired \(device.name) \(device.address) connected=\(device.isConnected) tw4=\(device.looksLikeTW4)")
        }
    }

    func connect() async {
        guard let address = selectedAddress else {
            errorText = "Select a paired device first."
            return
        }
        await runPass(connectFirst: true, address: address)
    }

    func refresh() async {
        guard isConnected else { return }
        await runPass(connectFirst: false, address: selectedAddress)
    }

    func disconnect() {
        transport.disconnect()
        isConnected = false
        isBusy = false
        status = "Disconnected."
        appendLog(.info, "Disconnected.")
    }

    private func runPass(connectFirst: Bool, address: String?) async {
        guard !isBusy else { return }
        isBusy = true
        errorText = nil
        rows = []
        log = []
        defer { isBusy = false }

        do {
            if connectFirst {
                guard let address else {
                    throw ProtocolError.transport("Select a paired device first.")
                }
                status = "Opening RFCOMM…"
                appendLog(.info, "Connect started for \(address).")
                try await transport.connect(address: address)
                isConnected = true
                appendLog(.info, "RFCOMM is open.")
            }

            status = "Reading identity…"
            for request in CommandCatalog.identityReads {
                let pdu = try await transport.request(request)
                let decoded = try Decoders.decode(request: request, payload: pdu.payload)
                append(request: request, decoded: decoded, payload: pdu.payload)
                if request.command == 0x1201 {
                    let version = try Decoders.decodeFirmware(pdu.payload, request: request)
                    if version < FirmwareVersion.minimumSupported {
                        throw ProtocolError.firmwareTooOld(version)
                    }
                }
            }

            status = "Reading properties…"
            var queue = CommandCatalog.staticReadsAfterGate()
            var featureMore = false
            var pairedCount = 0
            var auracastIDs: [UInt8] = []

            while !queue.isEmpty {
                let request = queue.removeFirst()
                let decoded = try await read(request)

                if request.vendor == GaiaVendor.qualcomm && (request.command == 0x0001 || request.command == 0x0002) {
                    featureMore = decoded.extras["moredata"] == "1"
                    if featureMore {
                        queue.insert(CommandCatalog.supportedFeaturesNext(), at: 0)
                    }
                }
                if request.command == 0x1400, let count = Int(decoded.extras["count"] ?? "") {
                    pairedCount = count
                    queue.insert(contentsOf: CommandCatalog.pairedDeviceReads(count: pairedCount), at: 0)
                }
                if request.command == 0x2A22 {
                    auracastIDs = (decoded.extras["ids"] ?? "")
                        .split(separator: ",")
                        .compactMap { UInt8($0) }
                    queue.insert(contentsOf: auracastIDs.map(CommandCatalog.auracastReceiveState(sourceID:)), at: 0)
                }
            }

            status = "Read \(rows.count) properties. Writes are disabled."
        } catch {
            await failClosed(error)
        }
    }

    private func read(_ request: ReadRequest) async throws -> DecodedValue {
        let pdu = try await transport.request(request)
        let decoded = try Decoders.decode(request: request, payload: pdu.payload)
        append(request: request, decoded: decoded, payload: pdu.payload)
        return decoded
    }

    private func append(request: ReadRequest, decoded: DecodedValue, payload: Data) {
        rows.append(
            PropertyRow(
                id: "\(request.commandLabel)-\(rows.count)",
                name: request.name,
                command: request.commandLabel,
                writable: request.writable,
                value: decoded.text,
                rawHex: Hex.string(payload)
            )
        )
    }

    private func failClosed(_ error: Error) async {
        transport.disconnect()
        isConnected = false
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        errorText = message
        status = "Connection stopped."
        appendLog(.error, message)
    }

    private func appendLog(_ kind: AppLogEntry.Kind, _ message: String) {
        switch kind {
        case .info:
            AppLog.info(message)
        case .tx:
            AppLog.tx(message)
        case .rx:
            AppLog.rx(message)
        case .error:
            AppLog.error(message)
        }
    }
}
