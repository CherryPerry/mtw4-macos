import Combine
import Foundation
import MTW4Core

enum StatusSessionPhase: Equatable {
    case idle
    case opening
    case live
    case writing
    case retry
}

@MainActor
final class StatusSession: ObservableObject {
    @Published var headphoneName: String?
    @Published var status = "Looking for MOMENTUM TW 4."
    @Published var errorText: String?
    @Published var phase: StatusSessionPhase = .idle
    @Published var headphonesConnected = false
    @Published var headphonesFound = false
    @Published var deviceStatus: DeviceStatus?

    var isBusy: Bool { phase == .opening || phase == .writing }
    var isConnected: Bool {
        phase == .live || phase == .writing || (phase == .opening && deviceStatus != nil)
    }

    var displayedNoiseControlMode: NoiseControlMode {
        deviceStatus?.noiseControlMode ?? .off
    }

    var displayedAntiWindEnabled: Bool {
        deviceStatus?.antiWindEnabled ?? false
    }

    var showsAntiWindControl: Bool {
        displayedNoiseControlMode == .anc
    }

    private let gaia: GaiaSession
    private let monitor = BluetoothLinkMonitor()
    private var address: String?
    private var lastHeadphonesConnected = false
    private var retryTask: Task<Void, Never>?
    private var heldNotifications: [GaiaPDU] = []
    private var writeGeneration: UInt64?

    init(transport: any GaiaTransport = RFCOMMSession()) {
        gaia = GaiaSession(transport: transport)
        gaia.onNotification = { [weak self] pdu in
            self?.handleNotification(pdu)
        }
        gaia.onClosed = { [weak self] error in
            self?.handleSessionClosed(error)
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
        guard phase == .live else { return }
        await readStatus(connectFirst: false)
    }

    func setNoiseControlMode(_ mode: NoiseControlMode) async {
        guard let current = deviceStatus, displayedNoiseControlMode != mode else { return }
        guard phase == .live else { return }
        await write(from: current) {
            self.deviceStatus = current.applying(noiseControl: mode)
            for request in try CommandCatalog.noiseControlWrites(mode, from: current) {
                _ = try await self.gaia.write(request)
            }
            AppLog.sessionNotice("Wrote noise control \(mode.rawValue).")
        }
    }

    func setAntiWind(_ enabled: Bool) async {
        guard let current = deviceStatus, displayedNoiseControlMode == .anc, displayedAntiWindEnabled != enabled else { return }
        guard phase == .live else { return }
        await write(from: current) {
            self.deviceStatus = current.applying(antiWind: enabled)
            let request = try CommandCatalog.antiWindWrite(enabled: enabled)
            _ = try await self.gaia.write(request)
            AppLog.sessionNotice("Wrote Anti-wind \(enabled ? "on" : "off").")
        }
    }

    private func connect() async {
        guard let address else {
            status = "MOMENTUM TW 4 was not found."
            phase = .idle
            return
        }
        await readStatus(connectFirst: true, address: address)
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
            phase = .idle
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
            phase = .idle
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

        phase = .idle
        status = "\(discovered.name) is not connected."
    }

    private func queueAutoConnect(named name: String) {
        guard headphonesConnected else { return }
        guard phase == .idle || phase == .retry else { return }
        cancelRetry()
        phase = .opening
        status = "\(name) found. Opening session…"
        AppLog.sessionNotice("Opening session for \(name) address=\(address ?? "").")
        Task { await connect() }
    }

    private func readStatus(connectFirst: Bool, address: String? = nil) async {
        phase = .opening
        errorText = nil

        do {
            if connectFirst {
                guard let address else {
                    throw ProtocolError.transport("MOMENTUM TW 4 was not found.")
                }
                status = "Opening RFCOMM…"
                try await gaia.open(address: address, notificationFeatures: NotificationFeature.statusSubset)
                headphonesConnected = true
            } else {
                status = "Reading status…"
            }

            status = "Reading status…"
            var battery: BatteryLevels?
            var ancEnabled: Bool?
            var ancModes: ANCModeTable?
            var hearingEnabled: Bool?
            for request in CommandCatalog.statusReads {
                let pdu = try await gaia.request(request)
                switch request.command {
                case 0x0603:
                    battery = try Decoders.decodeBatteryLevels(pdu.payload, request: request)
                case 0x1A05:
                    ancEnabled = try Decoders.decodeANCEnabled(pdu.payload, request: request)
                case 0x1A01:
                    ancModes = try Decoders.decodeANCModes(pdu.payload, request: request)
                case 0x1805:
                    hearingEnabled = try Decoders.decodeTransparentHearingEnabled(pdu.payload, request: request)
                default:
                    break
                }
            }

            guard let battery, let ancEnabled, let ancModes, let hearingEnabled else {
                throw ProtocolError.transport("Status read was incomplete.")
            }
            deviceStatus = DeviceStatus(
                battery: battery,
                ancEnabled: ancEnabled,
                ancModes: ancModes,
                transparentHearingEnabled: hearingEnabled
            )
            phase = .live
            status = "Connected."
            AppLog.sessionNotice("Status read complete.")
        } catch {
            if (error as? ProtocolError) == .transport("Session was replaced.") {
                return
            }
            if phase == .idle {
                return
            }
            await failClosed(error)
        }
    }

    private func write(from current: DeviceStatus, _ work: () async throws -> Void) async {
        phase = .writing
        writeGeneration = gaia.generation
        heldNotifications = []
        errorText = nil
        do {
            try await work()
            guard writeGeneration == gaia.generation else { return }
            applyHeldNotifications()
            phase = .live
            writeGeneration = nil
        } catch let error as ProtocolError {
            guard writeGeneration == gaia.generation else { return }
            deviceStatus = current
            heldNotifications = []
            writeGeneration = nil
            if case .errorPDU = error {
                errorText = error.errorDescription
                status = "Write failed."
                phase = .live
                AppLog.sessionError(error.errorDescription ?? "Write failed.")
                return
            }
            await failClosed(error)
        } catch {
            guard writeGeneration == gaia.generation else { return }
            deviceStatus = current
            heldNotifications = []
            writeGeneration = nil
            await failClosed(error)
        }
    }

    private func handleNotification(_ pdu: GaiaPDU) {
        AppLog.sessionNotice(
            String(format: "Notification 0x%04X:0x%04X [%@]", pdu.vendor, pdu.command, Hex.string(pdu.payload))
        )
        if phase == .writing {
            heldNotifications.append(pdu)
            return
        }
        apply(pdu)
    }

    private func applyHeldNotifications() {
        for pdu in heldNotifications {
            apply(pdu)
        }
        heldNotifications = []
    }

    private func apply(_ pdu: GaiaPDU) {
        guard let current = deviceStatus else { return }
        do {
            if let next = try current.applyingNotification(pdu) {
                deviceStatus = next
            } else {
                AppLog.sessionNotice(
                    String(format: "Ignored notification 0x%04X:0x%04X [%@]", pdu.vendor, pdu.command, Hex.string(pdu.payload))
                )
            }
        } catch {
            Task { await failClosed(error) }
        }
    }

    private func handleSessionClosed(_ error: Error) {
        guard phase != .idle else { return }
        Task { await failClosed(error) }
    }

    private func failClosed(_ error: Error) async {
        let permanent: Bool
        if let protocolError = error as? ProtocolError {
            switch protocolError {
            case .firmwareTooOld, .notTW4:
                permanent = true
            default:
                permanent = false
            }
        } else {
            permanent = false
        }

        tearDownSession()
        deviceStatus = nil
        errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        status = "Connection stopped."
        AppLog.sessionError(errorText ?? "Connection stopped.")
        if permanent {
            phase = .idle
            return
        }
        scheduleRetry()
    }

    private func scheduleRetry() {
        cancelRetry()
        guard headphonesFound else {
            phase = .idle
            return
        }
        phase = .retry
        retryTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, phase == .retry, headphonesConnected else { return }
            AppLog.sessionNotice("Retrying session after failure.")
            queueAutoConnect(named: headphoneName ?? "MOMENTUM TW 4")
        }
    }

    private func cancelRetry() {
        retryTask?.cancel()
        retryTask = nil
    }

    private func tearDownSession() {
        gaia.disconnect()
        heldNotifications = []
        writeGeneration = nil
        if phase != .retry {
            phase = .idle
        }
    }
}
