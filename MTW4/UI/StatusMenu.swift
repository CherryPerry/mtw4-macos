import AppKit
import MTW4Core
import SwiftUI

struct StatusMenu: View {
    @ObservedObject var session: StatusSession
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(session.status)
        if let errorText = session.errorText {
            Text(errorText)
        }

        if let deviceStatus = session.deviceStatus {
            Divider()
            Menu(batteryTitle(deviceStatus.battery)) {
                Text("Left \(batteryLabel(deviceStatus.battery.left))")
                Text("Right \(batteryLabel(deviceStatus.battery.right))")
                Text("Case \(batteryLabel(deviceStatus.battery.caseLevel))")
            }

            Menu("Noise control \(session.displayedNoiseControlMode.rawValue)") {
                ForEach(NoiseControlMode.allCases) { mode in
                    Button {
                        Task { await session.setNoiseControlMode(mode) }
                    } label: {
                        if session.displayedNoiseControlMode == mode {
                            Label(mode.rawValue, systemImage: "checkmark")
                        } else {
                            Text(mode.rawValue)
                        }
                    }
                    .disabled(controlsDisabled)
                }
            }
            .disabled(controlsDisabled)

            if session.showsAntiWindControl {
                Button("Anti-wind \(session.displayedAntiWindEnabled ? "On" : "Off")") {
                    guard !session.isBusy else { return }
                    Task { await session.setAntiWind(!session.displayedAntiWindEnabled) }
                }
                .disabled(controlsDisabled)
            }
        }

        Divider()
        Button("Show") {
            openWindow(id: "status")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Exit") {
            NSApp.terminate(nil)
        }
    }

    private var controlsDisabled: Bool {
        session.isBusy || !session.isConnected
    }

    private func batteryTitle(_ battery: BatteryLevels) -> String {
        "Battery \(batterySlot(battery.left))/\(batterySlot(battery.right))/\(batterySlot(battery.caseLevel))"
    }

    private func batterySlot(_ value: Int?) -> String {
        value.map(String.init) ?? "?"
    }

    private func batteryLabel(_ value: Int?) -> String {
        value.map { "\($0)%" } ?? "Unknown"
    }
}
