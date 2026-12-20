# MTW4 macOS

macOS clients for Sennheiser MOMENTUM True Wireless 4. The earbuds speak GAIA v3 over Classic Bluetooth RFCOMM.

Open `MTW4-MacOS.xcodeproj`.

## Targets

| Target | Purpose |
|---|---|
| `MTW4Core` | Shared GAIA protocol, decoders, and RFCOMM transport |
| `MTW4` | Main app: battery, ANC status/mode, Transparent Hearing status |
| `MTW4Debug` | Protocol inspector: full GET catalog, property table, logs |
| `MTW4CoreTests` | Protocol and decoder tests |

Both apps are read-only. Pair the earbuds first. `MTW4` discovers MOMENTUM TW 4 automatically, opens and closes the RFCOMM session with the headphone link, and has no device picker or Connect/Disconnect buttons. `MTW4Debug` still uses the manual Connect flow.

## Build

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug build
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4Debug -configuration Debug build
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

GitHub Actions runs the same build and test commands on `macos-26`.

## Protocol

Use `docs/MOMENTUM_TW4_PROTOCOL.md` as the command source of truth. TW4 Transparent Hearing is `0x1800`–`0x1805`. Momentum 4 `ANC_Transparency` IDs `0x1A02` / `0x1A03` are absent from TW4.

## License

MIT. See [LICENSE](LICENSE).
