# MTW4Debug

Protocol debug app. Full catalog inspector: decoded property table, raw hex, TX/RX logs, live notification updates, and discrete writes.

## Owns

- `MTW4DebugApp.swift` — app entry
- `Session/DeviceSession.swift` — catalog walk, property table, logging
- `UI/ContentView.swift` — device picker, table, logs
- `Info.plist`, `MTW4Debug.entitlements`
- Shared `../AppIcon.icon` — Tahoe / current macOS Icon Composer source
- Shared `../scripts/copy-legacy-app-icon.sh` — builds macOS 15 `AppIcon.icns` with Icon Composer `ictool`

Import protocol, transport, and decoders from `MTW4Core`. Keep catalog and framing changes in that module.

## Read path

1. List paired devices and prefer a connected TW 4.
2. Open `GaiaSession`, which runs the identity gate and registers `NotificationFeature.debugCatalog`.
3. Walk `CommandCatalog.staticReadsAfterGate()`, including feature-page, paired-device, and Auracast follow-up reads.
4. Show each decoded value and raw payload. Keep the session open and apply later notifications to matching rows.
5. Discrete writable rows show a human-readable Write dropdown. Selecting a value sends that SET immediately. Match the dropdown from the response payload, not the decoded label.
6. Close the session when RFCOMM reports closed.

## Behavior

- Allow discrete SETs from the Write dropdown: on/off toggles, anti-wind, audio/prompt mode, sidetone, and BT compatibility. Leave MMI, range, and personalization writes disabled.
- Send one GET, register, or SET at a time. Disable Connect, Refresh, Reload, the device picker, and every Write dropdown while a command is in flight. Ignore a dropdown change that arrives while busy.
- After a SET, do not re-GET. Update Value from a notification when one arrives; Refresh remains the fallback.
- On a SET error PDU, show the error, keep the session, and restore the previous dropdown value.
- Plant a UI `LogTree` so `AppLog` lines appear in the Logs pane. The system tree still records the same lines.
- Fail closed on unexpected replies: disconnect and stop the pass.
- Handle notification PDUs: update matching rows, log notifications with no row, and keep the session. Non-notification unsolicited PDUs stop the session.
- Keep the main `MTW4` app limited to battery and exclusive Off / ANC / Transparency status, plus Anti-wind while ANC is enabled.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4Debug -configuration Debug build
```

Done when the debug app builds, registers notifications, presents the full GET table and logs, live-updates rows from notifications, and sends discrete SETs from the Write dropdown.
