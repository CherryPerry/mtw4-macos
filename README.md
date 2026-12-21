# MTW4 macOS

macOS clients for Sennheiser MOMENTUM True Wireless 4. The earbuds speak GAIA v3 over Classic Bluetooth RFCOMM.

Open `MTW4-MacOS.xcodeproj`.

## Targets

| Target | Purpose |
|---|---|
| `MTW4Core` | Shared GAIA protocol, decoders, and RFCOMM transport |
| `MTW4` | Menu-bar app: battery, ANC status/mode and control, Transparent Hearing status and control |
| `MTW4Debug` | Protocol inspector: full GET catalog, property table, logs, notification updates, discrete writes |
| `MTW4CoreTests` | Protocol and decoder tests |

Pair the earbuds first. `MTW4` is a menu-bar app with no Dock icon. It discovers MOMENTUM TW 4 automatically, opens and closes the RFCOMM session only while the headphone Classic link is already connected, and has no device picker or Connect/Disconnect buttons. The menu-bar icon is the Sennheiser S from the app icon, crossed out while the headset is disconnected. The menu shows status, and when status is available also battery, ANC mode, and Transparent Hearing. Show opens the status window; Exit quits. It registers battery, ANC, and Transparent Hearing notifications, live-updates those fields, and can SET ANC Off / On / Anti-wind and Transparent Hearing on/off. `MTW4Debug` still uses the manual Connect flow, registers for notifications after the identity gate, updates matching table rows when notifications arrive, and can SET discrete writable properties from the Write dropdown. One GET or SET runs at a time.

## Build

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4Debug -configuration Debug build
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

GitHub Actions runs the same build and test commands on `macos-26`.

## Protocol

Use `docs/MOMENTUM_TW4_PROTOCOL.md` as the command source of truth.

## License

MIT. See [LICENSE](LICENSE).
