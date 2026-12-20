# MTW4

Main macOS app. Shows battery levels, ANC status/mode, and Transparent Hearing status for a paired MOMENTUM TW 4.

## Owns

- `MTW4App.swift` — app entry
- `Session/StatusSession.swift` — connect, identity gate, status reads
- `UI/StatusView.swift` — status UI
- `Info.plist`, `MTW4.entitlements`
- Shared `../AppIcon.icon` — Tahoe / current macOS Icon Composer source
- Shared `../scripts/copy-legacy-app-icon.sh` — builds macOS 15 `AppIcon.icns` with Icon Composer `ictool`

Import protocol, transport, and models from `MTW4Core`. Keep this target limited to session flow and presentation.

## Read path

1. Watch Bluetooth devices through `BluetoothLinkMonitor` and discover MOMENTUM TW 4 automatically. Do not show a device picker.
2. Open RFCOMM through `RFCOMMSession` automatically, including the same baseband open that Debug uses when the Classic link is down.
3. If the earbuds disconnect, show that in the UI and wait for a system connect callback.
4. Run `CommandCatalog.identityReads` and apply the firmware gate.
5. Read `CommandCatalog.statusReads` and publish `DeviceStatus`.
6. On a system disconnect callback, close the session and show the earbuds as not connected.

Displayed fields:

- Battery: left, right, case when the payload includes them
- ANC status and product mode, plus anti-wind / comfort / adaptive
- Transparent Hearing on/off

## Behavior

- Stay read-only. Send only catalogued GET requests.
- Auto-connect when a TW 4 is found at launch, and again when a system connect callback reports the earbuds connected.
- Do not show Connect or Disconnect buttons. The session follows the headphone link.
- Keep Refresh for a manual status re-read while the session is open.
- Fail closed on protocol or transport errors: disconnect, clear status, show the error, then retry while the TW 4 is still present.
- Session and transport diagnostics go through `AppLog` to the system log tree. Do not add a packet log pane to this app.
- Unsolicited PDUs stop the session.
- Keep the debug property table and packet logs in `MTW4Debug`.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
```

Done when the app builds and the status screen still shows only battery, ANC, and Transparent Hearing.
