# MTW4

Main macOS menu-bar app. Shows battery levels and exclusive Off / ANC / Transparency noise control for a paired MOMENTUM TW 4, and can SET those modes plus Anti-wind while ANC is enabled.

## Owns

- `MTW4App.swift` — app entry, `MenuBarExtra`, and the status `Window`
- `Session/StatusSession.swift` — link follow, `DeviceStatus`, noise-control writes
- `UI/StatusMenu.swift` — menu-bar menu
- `UI/StatusView.swift` — status window UI
- `Info.plist`, `MTW4.entitlements`
- Shared `../AppIcon.icon` — Tahoe / current macOS Icon Composer source
- Shared `../scripts/copy-legacy-app-icon.sh` — builds macOS 15 `AppIcon.icns` with Icon Composer `ictool`

Import protocol, transport, and models from `MTW4Core`. Keep this target limited to session flow and presentation.

## Presentation

- Run as a menu-bar app. `LSUIElement` keeps it out of the Dock. Do not open the status window on launch.
- Own one `StatusSession` at app level so discovery and the RFCOMM session run while the window is closed.
- Menu-bar icon: the Sennheiser S from `AppIcon.icon/Assets/sennheiser-s.png` when the TW 4 link is connected, the same mark crossed out otherwise.
- Menu always shows status, Show, and Exit. Show opens the status window. Exit quits the app.
- When `DeviceStatus` is available, also show Battery `L/R/Case` with a per-earbud submenu, noise control with an Off / ANC / Transparency submenu, and Anti-wind as a click-to-toggle item labeled On or Off only while ANC is enabled.
- Keep the existing status window for the same displayed fields, Refresh, and noise-control / Anti-wind controls.

## Read path

1. Watch Bluetooth devices through `BluetoothLinkMonitor` and discover MOMENTUM TW 4 automatically. Do not show a device picker, Connect button, or Disconnect button.
2. Open RFCOMM and read status only when `PairedDevices` reports the TW 4 connected. That includes a live Bluetooth audio link even if IOBluetooth `isConnected()` is false. Leave a paired but idle headset alone.
3. If the earbuds disconnect, show that in the UI and wait for a system connect callback. When the link comes back, open RFCOMM and read status.
4. Open `GaiaSession` for identity, firmware gate, and `NotificationFeature.statusSubset`.
5. Read `CommandCatalog.statusReads` and publish `DeviceStatus`.
6. Keep the session open and apply battery, ANC, ANC mode, and Transparent Hearing notifications through `DeviceStatus.applyingNotification`.
7. On a system disconnect callback, close the session and show the earbuds as not connected.

Displayed fields:

- Battery: left, right, case when the payload includes them
- Noise control: Off, ANC, or Transparency. Transparency wins when Transparent Hearing is on.
- Anti-wind on/off, displayed only while noise control is ANC

Controls:

- Off / ANC / Transparency, using `CommandCatalog.noiseControlWrites`
- Anti-wind on/off, using `CommandCatalog.antiWindWrite`, only while ANC is enabled

## Behavior

- Send catalogued GET, status-subset register, and the displayed noise-control / Anti-wind SET requests only.
- Drive the UI from one phase: idle, opening, live, writing, retry. Disable Refresh and the noise-control controls while a command is in flight.
- Check the `GaiaSession` generation after every headset await, including SET. Ignore writes that resume after teardown.
- After a SET, wait for a notification to update the displayed value. Refresh remains the fallback.
- Keep Refresh for a manual status re-read while the session is open.
- Fail closed on protocol or transport errors: disconnect, clear status, show the error, then retry only while the TW 4 Classic link is still connected. Do not retry firmware-too-old or a non-TW4 model.
- On a SET error PDU, show the error and keep the session if the channel is still up.
- Session and transport diagnostics go through `AppLog` to the system log tree. Do not add a packet log pane to this app.
- Handle displayed notification PDUs. Ignore unknown or undisplayed notifications and keep the session. Non-notification unsolicited PDUs stop the session.
- Keep the debug property table and packet logs in `MTW4Debug`.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
```

Done when the app builds, stays out of the Dock, shows the menu-bar icon and menu, the status window still shows only the displayed fields, notifications update those fields, and noise-control / Anti-wind controls send the mapped SETs.
