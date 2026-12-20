# MTW4

Main macOS app. Shows battery levels, ANC status/mode, and Transparent Hearing status for a paired MOMENTUM TW 4.

## Owns

- `MTW4App.swift` — app entry
- `Session/StatusSession.swift` — connect, identity gate, status reads
- `UI/StatusView.swift` — status UI
- `Info.plist`, `MTW4.entitlements`

Import protocol, transport, and models from `MTW4Core`. Keep this target limited to session flow and presentation.

## Read path

1. List paired devices and prefer a connected TW 4.
2. Open RFCOMM through `RFCOMMSession`.
3. Run `CommandCatalog.identityReads` and apply the firmware gate.
4. Read `CommandCatalog.statusReads` and publish `DeviceStatus`.

Displayed fields:

- Battery: left, right, case when the payload includes them
- ANC status and product mode, plus anti-wind / comfort / adaptive
- Transparent Hearing on/off

## Behavior

- Stay read-only. Send only catalogued GET requests.
- Fail closed on protocol or transport errors: disconnect, clear status, show the error.
- Unsolicited PDUs stop the session.
- Keep the debug property table and packet logs in `MTW4Debug`.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
```

Done when the app builds and the status screen still shows only battery, ANC, and Transparent Hearing.
