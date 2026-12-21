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
    var vendor: UInt16
    var getCommand: UInt16
    var payload: Data
    var responsePayload: Data
    var writeChoices: [WriteChoice]
    var selectedWriteID: String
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

    private let gaia: GaiaSession
    private var passGeneration: UInt64?

    init(transport: any GaiaTransport = RFCOMMSession()) {
        gaia = GaiaSession(transport: transport)
        AppLog.plant(
            CallbackLogTree { [weak self] entry in
                Task { @MainActor in
                    self?.log.append(entry)
                }
            }
        )
        appendLog(.info, "App ready. Select a paired MOMENTUM TW 4 and connect.")
        gaia.onNotification = { [weak self] pdu in
            self?.handleNotification(pdu)
        }
        gaia.onClosed = { [weak self] error in
            self?.handleSessionClosed(error)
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
        gaia.disconnect()
        isConnected = false
        isBusy = false
        passGeneration = nil
        status = "Disconnected."
        appendLog(.info, "Disconnected.")
    }

    private func runPass(connectFirst: Bool, address: String?) async {
        guard !isBusy else { return }
        isBusy = true
        errorText = nil
        rows = []
        log = []
        defer {
            if passGeneration == nil || passGeneration == gaia.generation {
                isBusy = false
            }
        }

        do {
            if connectFirst {
                guard let address else {
                    throw ProtocolError.transport("Select a paired device first.")
                }
                status = "Opening RFCOMM…"
                appendLog(.info, "Connect started for \(address).")
                let identity = try await gaia.open(
                    address: address,
                    notificationFeatures: NotificationFeature.debugCatalog
                )
                passGeneration = gaia.generation
                isConnected = true
                appendLog(.info, "RFCOMM is open.")
                for (request, pdu) in identity {
                    let decoded = try Decoders.decode(request: request, payload: pdu.payload)
                    append(request: request, decoded: decoded, payload: pdu.payload)
                }
                for request in CommandCatalog.registerNotifications(NotificationFeature.debugCatalog) {
                    appendLog(.info, "Registered \(request.commandLabel).")
                }
            } else {
                passGeneration = gaia.generation
                status = "Reading identity…"
                for request in CommandCatalog.identityReads {
                    let pdu = try await gaia.request(request)
                    let decoded = try Decoders.decode(request: request, payload: pdu.payload)
                    append(request: request, decoded: decoded, payload: pdu.payload)
                    if request.command == 0x1201 {
                        let version = try Decoders.decodeFirmware(pdu.payload, request: request)
                        if version < FirmwareVersion.minimumSupported {
                            throw ProtocolError.firmwareTooOld(version)
                        }
                    }
                }

                status = "Registering notifications…"
                for request in CommandCatalog.registerNotifications(NotificationFeature.debugCatalog) {
                    _ = try await gaia.request(request)
                    appendLog(.info, "Registered \(request.commandLabel).")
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

            status = "Read \(rows.count) properties. Listening for notifications. Discrete writes are enabled."
        } catch {
            if (error as? ProtocolError) == .transport("Session was replaced.") {
                return
            }
            await failClosed(error)
        }
    }

    private func read(_ request: ReadRequest) async throws -> DecodedValue {
        let pdu = try await gaia.request(request)
        let decoded = try Decoders.decode(request: request, payload: pdu.payload)
        append(request: request, decoded: decoded, payload: pdu.payload)
        return decoded
    }

    func write(rowID: String, choiceID: String) async {
        guard isConnected, !isBusy else { return }
        guard let index = rows.firstIndex(where: { $0.id == rowID }) else { return }
        let row = rows[index]
        guard let choice = row.writeChoices.first(where: { $0.id == choiceID }) else { return }
        if row.selectedWriteID == choiceID { return }

        let previousSelection = row.selectedWriteID
        rows[index].selectedWriteID = choiceID
        errorText = nil
        status = "Writing \(row.name)…"
        isBusy = true
        let current = gaia.generation
        defer {
            if current == gaia.generation {
                isBusy = false
            }
        }

        do {
            let request = readRequest(for: row)
            let write = try CommandCatalog.writeRequest(for: request, choice: choice)
            _ = try await gaia.write(write)
            guard current == gaia.generation else { return }
            appendLog(.info, "Wrote \(row.name) \(choice.label) \(write.commandLabel).")
            status = "Wrote \(row.name): \(choice.label). Waiting for a notification or Refresh."
        } catch let error as ProtocolError {
            guard current == gaia.generation else { return }
            rows[index].selectedWriteID = previousSelection
            if case .errorPDU = error {
                let message = error.errorDescription ?? error.localizedDescription
                errorText = message
                status = "Write failed."
                appendLog(.error, message)
                return
            }
            await failClosed(error)
        } catch {
            guard current == gaia.generation else { return }
            rows[index].selectedWriteID = previousSelection
            await failClosed(error)
        }
    }

    private func append(request: ReadRequest, decoded: DecodedValue, payload: Data) {
        let choices = CommandCatalog.discreteWriteChoices(for: request)
        rows.append(
            PropertyRow(
                id: rowID(vendor: request.vendor, command: request.command, payload: request.payload),
                name: request.name,
                command: request.commandLabel,
                writable: request.writable,
                value: decoded.text,
                rawHex: Hex.string(payload),
                vendor: request.vendor,
                getCommand: request.command,
                payload: request.payload,
                responsePayload: payload,
                writeChoices: choices,
                selectedWriteID: CommandCatalog.selectedWriteID(for: request, payload: payload) ?? ""
            )
        )
    }

    private func readRequest(for row: PropertyRow) -> ReadRequest {
        CommandCatalog.read(
            row.name,
            vendor: row.vendor,
            command: row.getCommand,
            payload: row.payload,
            writable: row.writable,
            writeCommand: writeCommand(for: row)
        )
    }

    private func writeCommand(for row: PropertyRow) -> UInt16? {
        CommandCatalog.knownRead(vendor: row.vendor, command: row.getCommand)?.writeCommand
            ?? CommandCatalog.staticReadsAfterGate().first {
                $0.vendor == row.vendor && $0.command == row.getCommand && $0.payload == row.payload
            }?.writeCommand
    }

    private func handleNotification(_ pdu: GaiaPDU) {
        appendLog(
            .info,
            String(format: "Notification 0x%04X:0x%04X [%@]", pdu.vendor, pdu.command, Hex.string(pdu.payload))
        )
        do {
            switch try Decoders.interpretNotification(pdu) {
            case .updates(let updates):
                for update in updates {
                    apply(update)
                }
            case .logOnly(let detail):
                appendLog(.info, detail)
            case .unknown:
                appendLog(
                    .info,
                    String(format: "Unhandled notification 0x%04X:0x%04X [%@]", pdu.vendor, pdu.command, Hex.string(pdu.payload))
                )
            }
        } catch {
            Task { await failClosed(error) }
        }
    }

    private func apply(_ update: NotificationRowUpdate) {
        let id = rowID(vendor: update.vendor, command: update.command, payload: update.payload)
        guard let index = rows.firstIndex(where: { $0.id == id }) else {
            appendLog(.info, "Notification for \(update.decoded.text) arrived before the matching row.")
            return
        }
        rows[index].value = update.decoded.text
        rows[index].rawHex = update.rawHex
        rows[index].responsePayload = update.responsePayload
        let request = readRequest(for: rows[index])
        rows[index].selectedWriteID = CommandCatalog.selectedWriteID(for: request, payload: update.responsePayload) ?? rows[index].selectedWriteID
        appendLog(.info, "Updated \(rows[index].name): \(update.decoded.text)")
    }

    private func rowID(vendor: UInt16, command: UInt16, payload: Data) -> String {
        "\(GaiaCommandID(vendor: vendor, command: command).label)[\(Hex.string(payload))]"
    }

    private func handleSessionClosed(_ error: Error) {
        guard isConnected || isBusy else { return }
        Task { await failClosed(error) }
    }

    private func failClosed(_ error: Error) async {
        gaia.disconnect()
        isConnected = false
        isBusy = false
        passGeneration = nil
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
