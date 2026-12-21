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

- Framing, command IDs, payload layouts, RFCOMM UUID, and ANC product-mode mapping follow the protocol doc.
- `CommandCatalog.assertReadable` is the GET gate. `CommandCatalog.assertSendable` also allows Sennheiser `0x0007` register requests. `CommandCatalog.assertWritable` allows the discrete SET list used by Debug and the main app. `CommandCatalog.write` still refuses raw writes.
- `CommandCatalog.registerNotifications` takes a caller-supplied feature list and builds one `0x0007` request per feature. Debug uses `NotificationFeature.debugCatalog`. The main app uses `NotificationFeature.statusSubset`.
- `CommandCatalog.noiseControlWrites` returns the Off / ANC / Transparency SET sequence for the current `DeviceStatus`. `CommandCatalog.antiWindWrite` returns the ANC-only Anti-wind SET.
- Unexpected frames, vendors, and payloads fail closed. Unsolicited PDUs fail closed unless the caller handles notifications.
- Identity gate: model ID contains `MTW4`, firmware `>= 5.13.1`.
- Public types used by the apps stay `public`.
- `PairedDevices.connectedTW4` returns a TW 4 from the connected-device list.
- `PairedDevices.preferredTW4` selects a connected TW 4 first, then any paired TW 4.
- `PairedDevices` marks a device connected when IOBluetooth reports connected, or when CoreAudio has a live Bluetooth device whose UID contains that address. MOMENTUM TW 4 can play audio while `IOBluetoothDevice.isConnected()` is still false.
- `BluetoothLinkMonitor` publishes the paired-device list on start, whenever IOBluetooth reports a connect or disconnect, and whenever the CoreAudio device list changes.
- Log through `AppLog`. Planted `LogTree`s receive every entry. `SystemLogTree` writes unified logging; Debug plants a UI tree for the on-screen log.

## Status reads used by MTW4

`CommandCatalog.statusReads`: battery, ANC status, ANC modes, Transparent Hearing status. Debug catalog also reads ANC transparency mix `0x1A03`.

Main-app writes: `CommandCatalog.noiseControlWrites` and `CommandCatalog.antiWindWrite`.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

Done when protocol tests pass and both app targets still compile against this module.
