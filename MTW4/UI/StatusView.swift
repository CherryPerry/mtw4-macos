import SwiftUI
import MTW4Core

struct StatusView: View {
    @StateObject private var session = StatusSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            statusBanner
            if let deviceStatus = session.deviceStatus {
                batteryCard(deviceStatus.battery)
                ancCard(deviceStatus)
                hearingCard(deviceStatus.transparentHearingEnabled)
            } else {
                emptyState
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(minWidth: 480, minHeight: 500)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Picker("Device", selection: $session.selectedAddress) {
                Text("Select device").tag(String?.none)
                ForEach(session.devices) { device in
                    Text(deviceLabel(device)).tag(Optional(device.address))
                }
            }

            Button("Reload") {
                session.refreshDevices()
            }
            .disabled(session.isBusy)

            Spacer()

            Button("Connect") {
                Task { await session.connect() }
            }
            .disabled(session.isBusy || session.selectedAddress == nil || session.isConnected)

            Button("Refresh") {
                Task { await session.refresh() }
            }
            .disabled(session.isBusy || !session.isConnected)

            Button("Disconnect") {
                session.disconnect()
            }
            .disabled(!session.isConnected && !session.isBusy)
        }
    }

    private var statusBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.status)
                .font(.headline)
            if let errorText = session.errorText {
                Text(errorText)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var emptyState: some View {
        Text("Connect to read battery, ANC, and Transparent Hearing.")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
    }

    private func batteryCard(_ battery: BatteryLevels) -> some View {
        statusCard(title: "Battery") {
            HStack(spacing: 16) {
                batteryValue("Left", battery.left)
                if battery.reportedCount > 1 {
                    batteryValue("Right", battery.right)
                }
                if battery.reportedCount > 2 {
                    batteryValue("Case", battery.caseLevel)
                }
            }
        }
    }

    private func ancCard(_ status: DeviceStatus) -> some View {
        statusCard(title: "ANC") {
            VStack(alignment: .leading, spacing: 8) {
                labeledValue("Status", status.ancEnabled ? "On" : "Off")
                labeledValue("Mode", status.ancProductMode.rawValue)
                labeledValue("Anti-wind", ancStateLabel(status.ancModes.antiWind, allowsAuto: true))
                labeledValue("Comfort", ancStateLabel(status.ancModes.comfort, allowsAuto: false))
                labeledValue("Adaptive", ancStateLabel(status.ancModes.adaptive, allowsAuto: false))
            }
        }
    }

    private func hearingCard(_ enabled: Bool) -> some View {
        statusCard(title: "Transparent Hearing") {
            labeledValue("Status", enabled ? "On" : "Off")
        }
    }

    private func statusCard<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func batteryValue(_ title: String, _ value: Int?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .foregroundStyle(.secondary)
            Text(value.map { "\($0)%" } ?? "Unknown")
                .font(.title2.monospacedDigit())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func labeledValue(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }

    private func ancStateLabel(_ value: UInt8, allowsAuto: Bool) -> String {
        switch value {
        case 0: return "Off"
        case 1: return "On"
        case 2 where allowsAuto: return "Auto"
        default: return "\(value)"
        }
    }

    private func deviceLabel(_ device: PairedBluetoothDevice) -> String {
        let connection = device.isConnected ? "connected" : "paired"
        return "\(device.name) (\(connection))"
    }
}
