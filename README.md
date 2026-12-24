# MTW4 macOS

macOS clients for Sennheiser MOMENTUM True Wireless 4. The earbuds speak GAIA v3 over Classic Bluetooth RFCOMM.

Open `MTW4-MacOS.xcodeproj`.

## Targets

| Target | Purpose |
|---|---|
| `MTW4Core` | Shared GAIA protocol, decoders, RFCOMM transport, and GAIA session |
| `MTW4` | Menu-bar app: battery, exclusive Off / ANC / Transparency control, and Anti-wind while ANC is enabled |
| `MTW4Debug` | Protocol inspector: full GET catalog, property table, logs, notification updates, discrete writes |
| `MTW4CoreTests` | Protocol, decoder, transport, and session tests |

Pair the earbuds first. `MTW4` is a menu-bar app with no Dock icon. It discovers MOMENTUM TW 4 automatically, opens and closes the RFCOMM session only while the headphone Classic link is already connected, and has no device picker or Connect/Disconnect buttons. The menu-bar icon is the Sennheiser S from the app icon, crossed out while the headset is disconnected. The menu shows status, and when status is available also battery, noise control, and Anti-wind while ANC is enabled. Show opens the status window; Exit quits. It registers battery, ANC, and Transparent Hearing notifications, live-updates those fields, and can SET Off / ANC / Transparency plus Anti-wind on/off while ANC is enabled. `MTW4Debug` still uses the manual Connect flow, registers for notifications after the identity gate, updates matching table rows when notifications arrive, and can SET discrete writable properties from the Write dropdown. One GET or SET runs at a time.

## Build

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4Debug -configuration Debug build
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

GitHub Actions runs the same build and test commands on `xcode-27` with Xcode 27.3.

## Protocol

Use `docs/MOMENTUM_TW4_PROTOCOL.md` as the command source of truth.

## License

MIT. See [LICENSE](LICENSE).
