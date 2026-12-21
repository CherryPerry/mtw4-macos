# MTW4CoreTests

Unit tests for `MTW4Core`. Cover framing, firmware gates, catalog allowlists, payload decoders, the RFCOMM command slot, and `GaiaSession`.

## Owns

- `ProtocolTests.swift`
- `TransportTests.swift`
- `SessionTests.swift`
- `MemoryHeadset.swift`

Import `@testable import MTW4Core`. Add a test here when core framing, catalog, decoder, transport, or session behavior changes. Drive session tests through `MemoryHeadset`.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

Done when the suite passes.
