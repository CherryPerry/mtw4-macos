import Combine
import Foundation
import MTW4Core

@MainActor
final class StatusSession: ObservableObject {
    @Published var headphoneName: String?
    @Published var status = "Looking for MOMENTUM TW 4."
    @Published var errorText: String?
    @Published var isBusy = false
    @Published var isConnected = false
    @Published var headphonesConnected = false
    @Published var headphonesFound = false
    @Published var deviceStatus: DeviceStatus?

    private let transport = RFCOMMSession()
    private let monitor = BluetoothLinkMonitor()
    private var address: String?
    private var lastHeadphonesConnected = false
    private var connectQueued = false
    private var retryTask: Task<Void, Never>?
    private var sessionID = 0

    init() {
        transport.onUnsolicited = { [weak self] pdu in
            Task { @MainActor in
                await self?.failClosed(
                    ProtocolError.invalidFrame(
                        String(format: "Unsolicited PDU vendor 0x%04X command 0x%04X payload %@", pdu.vendor, pdu.command, Hex.string(pdu.payload))
                    )
                )
            }
        }
        transport.onClosed = { [weak self] in
            Task { @MainActor in
                self?.handleTransportClosed()
            }
        }
        monitor.onDevicesChanged = { [weak self] devices in
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.applyDevices(devices)
                }
            } else {
                Task { @MainActor in
                    self?.applyDevices(devices)
                }
            }
        }
        monitor.start()
        AppLog.sessionNotice("MTW4 session started.")
    }

    func refresh() async {
        guard isConnected else { return }
        await runPass(connectFirst: false, address: address)
    }

    private func connect() async {
        defer { connectQueued = false }
        guard let address else {
            status = "MOMENTUM TW 4 was not found."
            return
        }
        await runPass(connectFirst: true, address: address)
    }

    private func applyDevices(_ devices: [PairedBluetoothDevice]) {
        let discovered = PairedDevices.preferredTW4(in: devices)
        let previousAddress = address
        address = discovered?.address
        headphoneName = discovered?.name
        headphonesFound = discovered != nil
        headphonesConnected = discovered?.isConnected ?? false
        let becameConnected = headphonesConnected && !lastHeadphonesConnected
        let becameDisconnected = !headphonesConnected && lastHeadphonesConnected
        lastHeadphonesConnected = headphonesConnected

        if previousAddress != address, isConnected || isBusy {
            tearDownSession()
            deviceStatus = nil
        }

        guard let discovered else {
            cancelRetry()
            if isConnected || isBusy {
                tearDownSession()
            }
            deviceStatus = nil
            errorText = nil
            status = "MOMENTUM TW 4 was not found."
            AppLog.sessionNotice("No MOMENTUM TW 4 in the Bluetooth device list.")
            return
        }

        if becameDisconnected {
            cancelRetry()
            if isConnected || isBusy {
                tearDownSession()
            }
            deviceStatus = nil
            errorText = nil
            status = "\(discovered.name) disconnected."
            AppLog.sessionNotice("\(discovered.name) disconnected.")
            return
        }

        if isConnected || isBusy {
            return
        }

        if headphonesConnected || becameConnected || previousAddress == nil {
            queueAutoConnect(named: discovered.name)
            return
        }

        status = "\(discovered.name) is not connected."
    }

    private func queueAutoConnect(named name: String) {
        guard !connectQueued, !isBusy, !isConnected else { return }
        cancelRetry()
        connectQueued = true
        status = "\(name) found. Opening session…"
        AppLog.sessionNotice("Opening session for \(name) address=\(address ?? "").")
        Task { await connect() }
    }

    private func handleTransportClosed() {
        guard isConnected || isBusy else { return }
        isConnected = false
        deviceStatus = nil
        let latest = PairedDevices.list()
        let stillConnected = PairedDevices.preferredTW4(in: latest)?.isConnected ?? false
        if stillConnected {
            Task { await failClosed(ProtocolError.transport("RFCOMM channel closed.")) }
        } else {
            applyDevices(latest)
        }
    }

    private func runPass(connectFirst: Bool, address: String?) async {
        guard !isBusy else { return }
        sessionID += 1
        let currentSession = sessionID
        isBusy = true
        errorText = nil
        defer {
            if currentSession == sessionID {
                isBusy = false
            }
        }

        do {
            if connectFirst {
                guard let address else {
                    throw ProtocolError.transport("MOMENTUM TW 4 was not found.")
                }
                status = "Opening RFCOMM…"
                try await transport.connect(address: address)
                guard currentSession == sessionID else { return }
                isConnected = true
                headphonesConnected = true
            }

            status = "Reading identity…"
            for request in CommandCatalog.identityReads {
                let pdu = try await transport.request(request)
                _ = try Decoders.decode(request: request, payload: pdu.payload)
                if request.command == 0x1201 {
                    let version = try Decoders.decodeFirmware(pdu.payload, request: request)
                    if version < FirmwareVersion.minimumSupported {
                        throw ProtocolError.firmwareTooOld(version)
                    }
                }
            }

            status = "Reading status…"
            let batteryPDU = try await transport.request(CommandCatalog.batteryRead)
            let battery = try Decoders.decodeBatteryLevels(batteryPDU.payload, request: CommandCatalog.batteryRead)

            let ancStatusPDU = try await transport.request(CommandCatalog.ancStatusRead)
            let ancEnabled = try Decoders.decodeANCEnabled(ancStatusPDU.payload, request: CommandCatalog.ancStatusRead)

            let ancModesPDU = try await transport.request(CommandCatalog.ancModesRead)
            let ancModes = try Decoders.decodeANCModes(ancModesPDU.payload, request: CommandCatalog.ancModesRead)

            let hearingPDU = try await transport.request(CommandCatalog.transparentHearingStatusRead)
            let hearingEnabled = try Decoders.decodeTransparentHearingEnabled(
                hearingPDU.payload,
                request: CommandCatalog.transparentHearingStatusRead
            )

            guard currentSession == sessionID else { return }
            deviceStatus = DeviceStatus(
                battery: battery,
                ancEnabled: ancEnabled,
                ancModes: ancModes,
                transparentHearingEnabled: hearingEnabled
            )
            status = "Connected."
            AppLog.sessionNotice("Status read complete.")
        } catch {
            guard currentSession == sessionID else { return }
            await failClosed(error)
        }
    }

    private func failClosed(_ error: Error) async {
        tearDownSession()
        deviceStatus = nil
        errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        status = "Connection stopped."
        AppLog.sessionError(errorText ?? "Connection stopped.")
        scheduleRetry()
    }

    private func scheduleRetry() {
        cancelRetry()
        guard headphonesFound else { return }
        retryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, !isConnected, !isBusy, headphonesFound else { return }
            AppLog.sessionNotice("Retrying session after failure.")
            queueAutoConnect(named: headphoneName ?? "MOMENTUM TW 4")
        }
    }

    private func cancelRetry() {
        retryTask?.cancel()
        retryTask = nil
    }

    private func tearDownSession() {
        sessionID += 1
        transport.disconnect()
        isConnected = false
        isBusy = false
    }
}
