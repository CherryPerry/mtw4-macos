import SwiftUI

@main
struct MTW4App: App {
    var body: some Scene {
        WindowGroup("MTW4") {
            StatusView()
        }
        .defaultSize(width: 520, height: 740)
    }
}
