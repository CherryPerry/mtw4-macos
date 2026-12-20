# MTW4Debug

Protocol debug app. This is the original GET inspector: full catalog, decoded property table, raw hex, and TX/RX logs.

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
4. Walk `CommandCatalog.staticReadsAfterGate()`, including feature-page, paired-device, and Auracast follow-up reads.
5. Show each decoded value and raw payload.

## Behavior

- Stay read-only. The table may mark a property writable for later work; sends still go through the GET allowlist.
- Plant a UI `LogTree` so `AppLog` lines appear in the Logs pane. The system tree still records the same lines.
- Fail closed on unexpected replies: disconnect and stop the pass.
- Unsolicited PDUs stop the session.
- Keep the main `MTW4` app limited to battery, ANC, and Transparent Hearing status.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4Debug -configuration Debug build
```

Done when the debug app builds and still presents the full GET table and logs.
