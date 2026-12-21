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
    @Published var pendingNoiseControlMode: NoiseControlMode?
    @Published var pendingAntiWindEnabled: Bool?

    var displayedNoiseControlMode: NoiseControlMode {
        pendingNoiseControlMode ?? deviceStatus?.noiseControlMode ?? .off
    }

    var displayedAntiWindEnabled: Bool {
        pendingAntiWindEnabled ?? deviceStatus?.antiWindEnabled ?? false
    }

    var showsAntiWindControl: Bool {
        displayedNoiseControlMode == .anc
    }

    private let transport = RFCOMMSession()
    private let monitor = BluetoothLinkMonitor()
    private var address: String?
    private var lastHeadphonesConnected = false
    private var connectQueued = false
    private var retryTask: Task<Void, Never>?
    private var sessionID = 0
    private var commandLocked = false
    private var writeInFlight = false
    private var heldBattery: BatteryLevels?
    private var heldANCEnabled: Bool?
    private var heldANCModes: ANCModeTable?
    private var heldHearingEnabled: Bool?

    init() {
        transport.onUnsolicited = { [weak self] pdu in
            Task { @MainActor in
                await self?.handleUnsolicited(pdu)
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

    func setNoiseControlMode(_ mode: NoiseControlMode) async {
        guard let current = deviceStatus, displayedNoiseControlMode != mode else { return }
        guard isConnected else { return }
        guard beginCommand() else { return }
        defer { finishWrite() }

        pendingNoiseControlMode = mode
        writeInFlight = true
        applyOptimisticNoiseControl(mode)
        errorText = nil
        do {
            for write in try CommandCatalog.noiseControlWrites(mode, from: current) {
                _ = try await transport.write(write)
            }
            AppLog.sessionNotice("Wrote noise control \(mode.rawValue).")
        } catch let error as ProtocolError {
            pendingNoiseControlMode = nil
            deviceStatus = current
            if case .errorPDU = error {
                errorText = error.errorDescription
                status = "Write failed."
                AppLog.sessionError(error.errorDescription ?? "Write failed.")
                return
            }
            await failClosed(error)
        } catch {
            pendingNoiseControlMode = nil
            deviceStatus = current
            await failClosed(error)
        }
    }

    func setAntiWind(_ enabled: Bool) async {
        guard let current = deviceStatus, displayedNoiseControlMode == .anc, displayedAntiWindEnabled != enabled else { return }
        guard isConnected else { return }
        guard beginCommand() else { return }
        defer { finishWrite() }

        pendingAntiWindEnabled = enabled
        writeInFlight = true
        updateStatus { $0.ancModes.antiWind = enabled ? 1 : 0 }
        errorText = nil
        do {
            let write = try CommandCatalog.antiWindWrite(enabled: enabled)
            _ = try await transport.write(write)
            AppLog.sessionNotice("Wrote Anti-wind \(enabled ? "on" : "off").")
        } catch let error as ProtocolError {
            pendingAntiWindEnabled = nil
            deviceStatus = current
            if case .errorPDU = error {
                errorText = error.errorDescription
                status = "Write failed."
                AppLog.sessionError(error.errorDescription ?? "Write failed.")
                return
            }
            await failClosed(error)
        } catch {
            pendingAntiWindEnabled = nil
            deviceStatus = current
            await failClosed(error)
        }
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

        if headphonesConnected {
            queueAutoConnect(named: discovered.name)
            return
        }

        status = "\(discovered.name) is not connected."
    }

    private func queueAutoConnect(named name: String) {
        guard headphonesConnected else { return }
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
        guard beginCommand() else { return }
        sessionID += 1
        let currentSession = sessionID
        errorText = nil
        defer {
            if currentSession == sessionID {
                endCommand()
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

            status = "Registering notifications…"
            for request in CommandCatalog.registerNotifications(NotificationFeature.statusSubset) {
                _ = try await transport.request(request)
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

    private func handleUnsolicited(_ pdu: GaiaPDU) async {
        guard isConnected || isBusy else { return }
        if pdu.packetType == .notification {
            await handleNotification(pdu)
            return
        }
        await failClosed(
            ProtocolError.invalidFrame(
                String(format: "Unsolicited PDU vendor 0x%04X command 0x%04X payload %@", pdu.vendor, pdu.command, Hex.string(pdu.payload))
            )
        )
    }

    private func handleNotification(_ pdu: GaiaPDU) async {
        AppLog.sessionNotice(
            String(format: "Notification 0x%04X:0x%04X [%@]", pdu.vendor, pdu.command, Hex.string(pdu.payload))
        )
        do {
            switch (pdu.vendor, pdu.command) {
            case (GaiaVendor.sennheiser, 0x0683):
                let battery = try Decoders.decodeBatteryLevels(pdu.payload, request: CommandCatalog.batteryRead)
                if writeInFlight {
                    heldBattery = battery
                } else {
                    updateStatus { $0.battery = battery }
                }
            case (GaiaVendor.sennheiser, 0x1A85):
                let enabled = try Decoders.decodeANCEnabled(pdu.payload, request: CommandCatalog.ancStatusRead)
                if writeInFlight {
                    heldANCEnabled = enabled
                } else {
                    updateStatus { $0.ancEnabled = enabled }
                }
            case (GaiaVendor.sennheiser, 0x1A81):
                let modes = try Decoders.decodeANCModes(pdu.payload, request: CommandCatalog.ancModesRead)
                if writeInFlight {
                    heldANCModes = modes
                } else {
                    updateStatus { $0.ancModes = modes }
                }
            case (GaiaVendor.sennheiser, 0x1885):
                let enabled = try Decoders.decodeTransparentHearingEnabled(
                    pdu.payload,
                    request: CommandCatalog.transparentHearingStatusRead
                )
                if writeInFlight {
                    heldHearingEnabled = enabled
                } else {
                    updateStatus { $0.transparentHearingEnabled = enabled }
                }
            default:
                AppLog.sessionNotice(
                    String(format: "Ignored notification 0x%04X:0x%04X [%@]", pdu.vendor, pdu.command, Hex.string(pdu.payload))
                )
            }
        } catch {
            await failClosed(error)
        }
    }

    private func updateStatus(_ mutate: (inout DeviceStatus) -> Void) {
        guard var status = deviceStatus else { return }
        mutate(&status)
        deviceStatus = status
    }

    private func applyOptimisticNoiseControl(_ mode: NoiseControlMode) {
        updateStatus { status in
            switch mode {
            case .off:
                status.ancEnabled = false
                status.transparentHearingEnabled = false
            case .anc:
                status.ancEnabled = true
                status.transparentHearingEnabled = false
            case .transparency:
                status.transparentHearingEnabled = true
            }
        }
    }

    private func beginCommand() -> Bool {
        guard !commandLocked, !isBusy else { return false }
        commandLocked = true
        isBusy = true
        return true
    }

    private func endCommand() {
        commandLocked = false
        isBusy = false
        writeInFlight = false
    }

    private func finishWrite() {
        applyHeldNotifications()
        pendingNoiseControlMode = nil
        pendingAntiWindEnabled = nil
        endCommand()
    }

    private func applyHeldNotifications() {
        if let heldBattery {
            updateStatus { $0.battery = heldBattery }
        }
        if let heldANCEnabled {
            updateStatus { $0.ancEnabled = heldANCEnabled }
        }
        if let heldANCModes {
            updateStatus { $0.ancModes = heldANCModes }
        }
        if let heldHearingEnabled {
            updateStatus { $0.transparentHearingEnabled = heldHearingEnabled }
        }
        heldBattery = nil
        heldANCEnabled = nil
        heldANCModes = nil
        heldHearingEnabled = nil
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
            guard !Task.isCancelled, !isConnected, !isBusy, headphonesConnected else { return }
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
        commandLocked = false
        writeInFlight = false
        pendingNoiseControlMode = nil
        pendingAntiWindEnabled = nil
        heldBattery = nil
        heldANCEnabled = nil
        heldANCModes = nil
        heldHearingEnabled = nil
    }
}
