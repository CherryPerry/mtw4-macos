# MTW4CoreTests

Unit tests for `MTW4Core`. Cover framing, firmware gates, catalog allowlists, and payload decoders.

## Owns

- `ProtocolTests.swift`

Import `@testable import MTW4Core`. Add a test here when core framing, catalog, or decoder behavior changes.

## Verify

```bash
xcodebuild -project MTW4-MacOS.xcodeproj -scheme MTW4 -configuration Debug test
```

Done when the suite passes.
