import Combine
import Foundation
import MTW4Core

@MainActor
final class StatusSession: ObservableObject {
    @Published var devices: [PairedBluetoothDevice] = []
    @Published var selectedAddress: String?
    @Published var status = "Select a paired MOMENTUM TW 4."
    @Published var errorText: String?
    @Published var isBusy = false
    @Published var isConnected = false
    @Published var deviceStatus: DeviceStatus?

    private let transport = RFCOMMSession()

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
        refreshDevices()
    }

    func refreshDevices() {
        devices = PairedDevices.list()
        if selectedAddress == nil {
            selectedAddress = devices.first(where: { $0.looksLikeTW4 && $0.isConnected })?.address
                ?? devices.first(where: \.looksLikeTW4)?.address
                ?? devices.first?.address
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
        deviceStatus = nil
        status = "Disconnected."
    }

    private func runPass(connectFirst: Bool, address: String?) async {
        guard !isBusy else { return }
        isBusy = true
        errorText = nil
        defer { isBusy = false }

        do {
            if connectFirst {
                guard let address else {
                    throw ProtocolError.transport("Select a paired device first.")
                }
                status = "Opening RFCOMM…"
                try await transport.connect(address: address)
                isConnected = true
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

            deviceStatus = DeviceStatus(
                battery: battery,
                ancEnabled: ancEnabled,
                ancModes: ancModes,
                transparentHearingEnabled: hearingEnabled
            )
            status = "Connected."
        } catch {
            await failClosed(error)
        }
    }

    private func failClosed(_ error: Error) async {
        transport.disconnect()
        isConnected = false
        deviceStatus = nil
        errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        status = "Connection stopped."
    }
}
