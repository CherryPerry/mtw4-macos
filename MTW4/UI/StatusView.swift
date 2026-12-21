import SwiftUI
import MTW4Core

struct StatusView: View {
    @ObservedObject var session: StatusSession

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                connectionCard
                statusBanner
                if let deviceStatus = session.deviceStatus {
                    batteryCard(deviceStatus.battery)
                    noiseControlCard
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
            labeledValue("Session", sessionPhaseLabel)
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
        if session.phase == .opening || session.phase == .writing {
            return "Reading battery and noise control."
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

    private var noiseControlCard: some View {
        statusCard(title: "Noise control") {
            VStack(alignment: .leading, spacing: 8) {
                Picker("Mode", selection: noiseControlSelection) {
                    ForEach(NoiseControlMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .allowsHitTesting(!controlsDisabled)
                if session.showsAntiWindControl {
                    Toggle("Anti-wind", isOn: antiWindSelection)
                        .allowsHitTesting(!controlsDisabled)
                }
            }
        }
    }

    private var controlsDisabled: Bool {
        session.isBusy || !session.isConnected
    }

    private var noiseControlSelection: Binding<NoiseControlMode> {
        Binding(
            get: { session.displayedNoiseControlMode },
            set: { mode in
                guard !session.isBusy else { return }
                Task { await session.setNoiseControlMode(mode) }
            }
        )
    }

    private var antiWindSelection: Binding<Bool> {
        Binding(
            get: { session.displayedAntiWindEnabled },
            set: { enabled in
                guard !session.isBusy else { return }
                Task { await session.setAntiWind(enabled) }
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

    private var sessionPhaseLabel: String {
        switch session.phase {
        case .live, .writing:
            return "Open"
        case .opening:
            return session.deviceStatus == nil ? "Opening" : "Open"
        case .retry:
            return "Retrying"
        case .idle:
            return "Closed"
        }
    }

    private func labeledValue(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
        }
    }
}
