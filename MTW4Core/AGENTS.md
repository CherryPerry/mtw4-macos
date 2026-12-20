# MTW4Core

Shared macOS library for MOMENTUM TW 4. Owns GAIA v3 framing, the GET catalog, payload decoders, structured status models, paired-device listing, Bluetooth connect/disconnect monitoring, and RFCOMM.

Apps import `MTW4Core`. Keep protocol and transport code in this module.

## Sources of truth

- Command IDs, framing, and payload layouts: `../docs/MOMENTUM_TW4_PROTOCOL.md`
- Client fallbacks: `../../MOMENTUM_TW4_CLIENT_FALLBACK.md`
- Tests: `../MTW4CoreTests/ProtocolTests.swift`

When a live GET disagrees with a note, update the protocol doc and the decoder together.

## Layout

- `Protocol/` — PDU, framing, catalog, decoders, errors
- `Transport/` — `RFCOMMSession`, `PairedDevices`, `BluetoothLinkMonitor`, `AppLog`
- `Models/` — `BatteryLevels`, `ANCModeTable`, `DeviceStatus`

## Behavior

- RFCOMM UUID is `A2129FF3-081B-4C45-8AFE-469D9C4842EC`. Look up the SDP record; use the cached record first.
- Frames are `FF 03 00 <payload_len>` with checksum off.
- One GAIA command in flight. Serialize on the matching response or error ID.
- `CommandCatalog.assertReadable` is the send gate. Writes stay disabled through `CommandCatalog.write`.
- Unexpected frames, vendors, payloads, and unsolicited PDUs fail closed.
- Identity gate: model ID contains `MTW4`, firmware `>= 5.13.1`.
- TW4 Transparent Hearing uses `0x1800`–`0x1805`. Keep Momentum 4 `0x1A02` / `0x1A03` on the blocked list.
- Public types used by the apps stay `public`.
- `PairedDevices.connectedTW4` returns a TW 4 from the connected-device list.
- `PairedDevices.preferredTW4` selects a connected TW 4 first, then any paired TW 4.
- `BluetoothLinkMonitor` publishes the paired-device list on start and whenever IOBluetooth reports a connect or disconnect.
- Log through `AppLog`. Planted `LogTree`s receive every entry. `SystemLogTree` writes unified logging; Debug plants a UI tree for the on-screen log.

## Status reads used by MTW4

`CommandCatalog.statusReads`: battery `0x0603`, ANC status `0x1A05`, ANC modes `0x1A01`, Transparent Hearing status `0x1805`.

ANC product mode: status off → Off; status on and anti-wind `> 0` → Anti-wind; otherwise On.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

Done when protocol tests pass and both app targets still compile against this module.
