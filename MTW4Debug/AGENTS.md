# MTW4Debug

Protocol debug app. Full catalog inspector: decoded property table, raw hex, TX/RX logs, and live notification updates.

## Owns

- `MTW4DebugApp.swift` — app entry
- `Session/DeviceSession.swift` — identity gate, catalog walk, logging
- `UI/ContentView.swift` — device picker, table, logs
- `Info.plist`, `MTW4Debug.entitlements`
- Shared `../AppIcon.icon` — Tahoe / current macOS Icon Composer source
- Shared `../scripts/copy-legacy-app-icon.sh` — builds macOS 15 `AppIcon.icns` with Icon Composer `ictool`

Import protocol, transport, and decoders from `MTW4Core`. Keep catalog and framing changes in that module.

## Read path

1. List paired devices and prefer a connected TW 4.
2. Open RFCOMM through `RFCOMMSession`.
3. Run `CommandCatalog.identityReads` and apply the firmware gate.
4. Register notifications with `CommandCatalog.registerNotifications(NotificationFeature.debugCatalog)`.
5. Walk `CommandCatalog.staticReadsAfterGate()`, including feature-page, paired-device, and Auracast follow-up reads.
6. Show each decoded value and raw payload. Keep the session open and apply later notifications to matching rows.

## Behavior

- Stay GET-only for property values in this pass. The table may mark a property writable for later work; sends still go through the GET/register allowlist.
- Send one GET or register at a time. Disable Connect, Refresh, Reload, and the device picker while a command is in flight.
- Plant a UI `LogTree` so `AppLog` lines appear in the Logs pane. The system tree still records the same lines.
- Fail closed on unexpected replies: disconnect and stop the pass.
- Handle notification PDUs: update matching rows, log notifications with no row, and keep the session. Non-notification unsolicited PDUs stop the session.
- Keep the main `MTW4` app limited to battery, ANC, and Transparent Hearing status.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4Debug -configuration Debug build
```

Done when the debug app builds, registers notifications, presents the full GET table and logs, and live-updates rows from notifications.
