# MTW4

Main macOS app. Shows battery levels, ANC status/mode, and Transparent Hearing status for a paired MOMENTUM TW 4, and can SET ANC product mode and Transparent Hearing.

## Owns

- `MTW4App.swift` — app entry
- `Session/StatusSession.swift` — connect, identity gate, status reads
- `UI/StatusView.swift` — status UI
- `Info.plist`, `MTW4.entitlements`
- Shared `../AppIcon.icon` — Tahoe / current macOS Icon Composer source
- Shared `../scripts/copy-legacy-app-icon.sh` — builds macOS 15 `AppIcon.icns` with Icon Composer `ictool`

Import protocol, transport, and models from `MTW4Core`. Keep this target limited to session flow and presentation.

## Read path

1. Watch Bluetooth devices through `BluetoothLinkMonitor` and discover MOMENTUM TW 4 automatically. Do not show a device picker, Connect button, or Disconnect button.
2. Open RFCOMM and read status only when `PairedDevices` reports the TW 4 connected. That includes a live Bluetooth audio link even if IOBluetooth `isConnected()` is false. Leave a paired but idle headset alone.
3. If the earbuds disconnect, show that in the UI and wait for a system connect callback. When the link comes back, open RFCOMM and read status.
4. Run `CommandCatalog.identityReads` and apply the firmware gate.
5. Register notifications with `CommandCatalog.registerNotifications(NotificationFeature.statusSubset)`.
6. Read `CommandCatalog.statusReads` and publish `DeviceStatus`.
7. Keep the session open and apply battery, ANC, and Transparent Hearing notifications to `DeviceStatus`.
8. On a system disconnect callback, close the session and show the earbuds as not connected.

Displayed fields:

- Battery: left, right, case when the payload includes them
- ANC status and product mode, plus anti-wind
- Transparent Hearing on/off

Controls:

- ANC Off / On / Anti-wind, using `CommandCatalog.ancProductModeWrites`
- Transparent Hearing on/off, using `CommandCatalog.transparentHearingStatusWrite`

## Behavior

- Send catalogued GET, status-subset register, and the displayed ANC/TH SET requests only.
- Send one GET, register, or SET at a time. Disable Refresh and the ANC/TH controls while a command is in flight.
- After a SET, wait for a notification to update the displayed value. Refresh remains the fallback.
- Keep Refresh for a manual status re-read while the session is open.
- Fail closed on protocol or transport errors: disconnect, clear status, show the error, then retry only while the TW 4 Classic link is still connected.
- On a SET error PDU, show the error and keep the session if the channel is still up.
- Session and transport diagnostics go through `AppLog` to the system log tree. Do not add a packet log pane to this app.
- Handle displayed notification PDUs. Ignore unknown or undisplayed notifications and keep the session. Non-notification unsolicited PDUs stop the session.
- Keep the debug property table and packet logs in `MTW4Debug`.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
```

Done when the app builds, the status screen still shows only the displayed fields, notifications update those fields, and ANC/TH controls send the mapped SETs.
