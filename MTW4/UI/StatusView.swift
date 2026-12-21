import SwiftUI
import MTW4Core

struct StatusView: View {
    @StateObject private var session = StatusSession()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                connectionCard
                statusBanner
                if let deviceStatus = session.deviceStatus {
                    batteryCard(deviceStatus.battery)
                    ancCard(deviceStatus)
                    hearingCard(deviceStatus.transparentHearingEnabled)
                } else {
                    emptyState
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 480, minHeight: 500)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Spacer()

            Button("Refresh") {
                Task { await session.refresh() }
            }
            .disabled(session.isBusy || !session.isConnected)
        }
    }

    private var connectionCard: some View {
        statusCard(title: "Headphones") {
            labeledValue("Device", session.headphoneName ?? "Not found")
            labeledValue("Link", session.headphonesConnected ? "Connected" : (session.headphonesFound ? "Not connected" : "Not found"))
            labeledValue("Session", session.isConnected ? "Open" : (session.isBusy ? "Opening" : "Closed"))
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
        Text(emptyStateText)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 180, alignment: .center)
    }

    private var emptyStateText: String {
        if !session.headphonesFound {
            return "MOMENTUM TW 4 was not found."
        }
        if session.isBusy {
            return "Reading battery, ANC, and Transparent Hearing."
        }
        if !session.headphonesConnected {
            return "MOMENTUM TW 4 is not connected."
        }
        return "Waiting for headphone status."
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
                Picker("Mode", selection: ancModeSelection) {
                    ForEach(ANCProductMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .allowsHitTesting(!controlsDisabled)
                labeledValue("Status", session.displayedANCEnabled ? "On" : "Off")
                labeledValue("Anti-wind", ancStateLabel(status.ancModes.antiWind, allowsAuto: true))
                labeledValue("Comfort", ancStateLabel(status.ancModes.comfort, allowsAuto: false))
                labeledValue("Adaptive", ancStateLabel(status.ancModes.adaptive, allowsAuto: false))
            }
        }
    }

    private func hearingCard(_ enabled: Bool) -> some View {
        statusCard(title: "Transparent Hearing") {
            Toggle("On", isOn: hearingSelection)
                .allowsHitTesting(!controlsDisabled)
        }
    }

    private var controlsDisabled: Bool {
        session.isBusy || !session.isConnected
    }

    private var ancModeSelection: Binding<ANCProductMode> {
        Binding(
            get: { session.displayedANCMode },
            set: { mode in
                guard !session.isBusy else { return }
                Task { await session.setANCProductMode(mode) }
            }
        )
    }

    private var hearingSelection: Binding<Bool> {
        Binding(
            get: { session.displayedHearingEnabled },
            set: { enabled in
                guard !session.isBusy else { return }
                Task { await session.setTransparentHearing(enabled) }
            }
        )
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
}
