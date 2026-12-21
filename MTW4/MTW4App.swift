import SwiftUI

@main
struct MTW4App: App {
    @StateObject private var session = StatusSession()

    var body: some Scene {
        MenuBarExtra {
            StatusMenu(session: session)
        } label: {
            Image(nsImage: StatusBarIcon.image(connected: session.headphonesConnected))
        }
        .menuBarExtraStyle(.menu)

        Window("MTW4", id: "status") {
            StatusView(session: session)
        }
        .defaultSize(width: 520, height: 740)
        .defaultLaunchBehavior(.suppressed)
    }
}
