# MOMENTUM True Wireless 4 — control protocol

Implementation notes for a host app (macOS or otherwise) that talks to Sennheiser MOMENTUM True Wireless 4 earbuds.

This document started as **static analysis** of Sennheiser Smart Control **4.9.5** (`versionCode` 178196), package `com.sennheiser.control`. A later macOS GET-only pass on a paired MOMENTUM TW 4 confirmed framing and several command behaviors; those live results are in §13. Items still marked **DUMP** need the raw table values or a Smart Control capture.

Primary sources:

- `com.sennheiser.control/assets/app/tw4.json` — TW4 device model
- `com.sennheiser.control/assets/app/features/*.json` — EQ, audio mode, find-device, Auracast, sound personalization
- `com.sennheiser.control/assets/app/bundle.js` — transport, framing, `Tw4Product`, EQ math
- `jadx-out/sources/com/sennheiser/bluetooth/` — Android RFCOMM / GATT I/O

Do **not** copy Momentum 4 ANC/transparency commands onto TW4. TW4 has no `ANC_Transparency` (`0x1A02` / `0x1A03`) in `tw4.json`. Transparency is the Transparent Hearing feature (`0x1800`–`0x1805`).

---

## 1. Device identity

| Field | Value |
|---|---|
| Product name in model | `True Wireless 4` |
| Article number | `700365` |
| Protocol | `GAIAV3` |
| Bluetooth name | `MOMENTUM TW 4` |
| Internal type | `MTW4` |
| Form factor | earbuds + charging case |

`Versions_GetModelId` (`0x1206`) returns a STRING. Smart Control maps these strings:

| Model ID string | Variant |
|---|---|
| `MTW4` | Graphite / default |
| `MTW4 Graphite` | Graphite |
| `MTW4 Black` | Graphite |
| `MTW4 Black Graphite` | Graphite |
| `MTW4 Silver` | White / Silver |
| `MTW4 White` | White / Silver |
| `MTW4 White Silver` | White / Silver |
| `MTW4 Copper` | Black / Copper |
| `MTW4 Black Copper` | Black / Copper |
| `MTW4 JD` | Gold |
| `MTW4 Denim` | Denim |

Firmware used for feature gates is `Service_SystemReleaseVersion` (`0x1201`): three **UINT16** values `Major.Minor.Patch`.

A second firmware property, `FirmwareVersions` (`0x1202`), returns a repeating UINT8 array of size 6. Prefer `0x1201` for version compares.

---

## 2. Transport

### 2.1 Preferred path: Classic Bluetooth RFCOMM

Smart Control sets, for `MTW4`:

| Config key | Value |
|---|---|
| `preferredTransportAndroid` | `CLASSIC` |
| `preferredTransportIOS` | `CLASSIC` |
| `bondingType` | `Herakles` |
| `rfcommService` | `A2129FF3-081B-4C45-8AFE-469D9C4842EC` |
| `mtu` | `165` |
| `disableCTKD` | `true` |
| `iapMinVersion` | `[4, 7, 0]` (iOS only) |
| `rfcommMinVersion` | **unset** — Classic is used regardless of firmware |

TW3 / Momentum 4 gate Classic on `rfcommMinVersion = 2.11.26`. TW4 does not.

On macOS:

1. Pair the earbuds as a normal Bluetooth audio device (A2DP).
2. Open an RFCOMM channel to UUID `A2129FF3-081B-4C45-8AFE-469D9C4842EC`.
3. Exchange framed GAIA v3 PDUs on that socket.

**Live macOS GET pass:** UUID `A2129FF3-081B-4C45-8AFE-469D9C4842EC` was present in the cached SDP records. The matching service was named GAIA. RFCOMM channel **12** was that device’s advertisement at the time. Look up the UUID and open the channel from the record. Do not hardcode 12.

On this Mac, `IOBluetoothDevice.performSDPQuery` returned status 0 and `sdpQueryComplete` never arrived. Use the cached UUID lookup first. Run a live SDP query only when the cache has no GAIA3 record.

**DUMP:** whether the UUID is advertised before pairing, whether Classic control works while A2DP is idle, and whether the SDP cache still contains GAIA after a Bluetooth or OS restart.

Related Classic UUIDs in the app (TW4 uses GAIA3):

| Name | UUID |
|---|---|
| GAIA3 SPP (TW4) | `A2129FF3-081B-4C45-8AFE-469D9C4842EC` |
| GAIA SPP (older) | `A2129FF3-081B-4C45-8AFE-469D9C4842EB` |
| Nautilus SPP | `1DDCE62A-ECB1-4455-8153-0743C87AEC9F` |

Android opens RFCOMM with `createRfcommSocketToServiceRecord(UUID)`.

### 2.2 Fallback path: BLE GATT

Use this if Classic RFCOMM is unavailable. TW4 BLE config:

| Role | UUID |
|---|---|
| Service | `FCFE` (`SONOVA_CONSUMER_HEARING_SERVICE`) |
| Write (commands) | `6333133B-23C1-11E5-B696-FEFF819CDC9F` |
| Read / notify (responses) | `6333133C-23C1-11E5-B696-FEFF819CDC9F` |
| Data | `6333133D-23C1-11E5-B696-FEFF819CDC9F` |
| Requested MTU | `165` |

Also present in the app, not selected for TW4 control:

| Name | UUID |
|---|---|
| Sennheiser service | `FDCE` |
| GAIA BLE service | `63331337-23C1-11E5-B696-FEFF819CDC9F` |
| GAIA write/read/data | `63331338` / `63331339` / `6333133A` |
| BLE pairing char | `63331379-23C1-11E5-B696-FEFF819CDC9F` |

BLE session:

1. Connect GATT.
2. Request MTU 165.
3. Enable notifications on `6333133C-…` (CCCD `0x0001`).
4. Write the **inner PDU only** (no `FF` framing) to `6333133B-…`.
5. Parse notifications from `6333133C-…` as inner PDUs.

Android `BluetoothLE.writeNextMessage()` calls `writeCharacteristic` without changing the characteristic write type. CCCD writes temporarily force write type `2` (`WRITE_TYPE_NO_RESPONSE`) and then restore the previous type.

**DUMP:** advertised service UUID (`FCFE` vs `FDCE`), characteristic properties (write vs write-without-response), actual MTU, and whether `6333133D` is used for control.

Herakles bonding / CTKD: TW4 sets `disableCTKD: true`. A control client that already has a Classic bond can ignore CTKD and open RFCOMM.

---

## 3. Packet framing

### 3.1 Inner PDU (both transports)

GAIA v3 command header is **4 bytes, big-endian**:

```
Offset  Size  Field
0       2     Vendor ID
2       2     Command ID
4       N     Payload
```

Vendors used by TW4:

| Vendor | ID | Use |
|---|---|---|
| Sennheiser | `0x0495` | almost all product commands |
| Qualcomm | `0x001D` | GAIA core: API version, serial, register notification, DFU tunnel |

All multi-byte integers in the payload are **big-endian**. `Gaia3Command` sets `littleEndian = false` and applies that to every parameter.

REAL32 is IEEE-754 float32, big-endian.

### 3.2 Command ID encoding

```
command_id = (feature_id << 9) | (type << 7) | command
```

| Type | Bits | Meaning | Example for `0x1A04` |
|---|---|---|---|
| 0 | `0x0000` | command | `0x1A04` |
| 1 | `0x0080` | notification | `0x1A84` |
| 2 | `0x0100` | response | `0x1B04` |
| 3 | `0x0180` | error | `0x1B84` |

Rules that match `tw4.json`:

- Response ID = command ID `| 0x0100`
- Notification ID = command ID `| 0x0080`
- Error ID = command ID `| 0x0180`

On an error PDU, `Gaia3Command.handleIncomingData` treats `(command_id & 0x0180) == 0x0180` and reads **one UINT8 error code** as the first payload byte.

Live error example for MMI GET `0x0495:0x1601 [00 00]`:

```
04 95  17 81  05
```

Vendor `0x0495`, error ID `0x1781` (`0x1601 | 0x0180`), status `0x05` invalid parameter.

Feature IDs implied by TW4 command ranges:

| Feature | ID | Register name |
|---|---|---|
| Core | 0 | `RegisterNotification_core` |
| Device | 2 | `RegisterNotification_Device` |
| Battery | 3 | `RegisterNotification_battery` |
| Generic audio | 4 | `RegisterNotification_genericAudio` |
| User EQ | 8 | `RegisterNotification_userEQ` |
| Versions | 9 | `RegisterNotification_versions` |
| Device management | 10 | `RegisterNotification_deviceManagement` |
| MMI | 11 | `RegisterNotification_mmi` |
| Transparent Hearing | 12 | `RegisterNotification_transparentHearing` |
| ANC | 13 | `RegisterNotification_ANC` |
| Fit test | 15 | `RegisterNotification_FitTest` |
| Personalized sound | 16 | `RegisterNotification_Personalized_Sound` |
| Auracast | 21 | `RegisterNotification_Auracast` |
| Find device | 22 | `RegisterNotification_FindDeviceIsDeviceRinging` |

Qualcomm-side register IDs (`vendor 0x001D`, command `0x0007`) also exist: core 0, earbud 1, audio curation 2, voice UI 3, debug 4, DFU 6. TW4 product setup uses the **Sennheiser** register command (`vendor 0x0495`, command `0x0007`).

### 3.3 RFCOMM wrapper (`SPPGaiaFramer(3)`)

Classic transport wraps each inner PDU:

```
Offset  Size  Field
0       1     0xFF start of frame
1       1     protocol version = 3
2       1     flags
3       1     payload length          if payload <= 254
3       2     payload length BE       if flags bit1 set
...     4     vendor + command
...     N     payload
...     1     XOR checksum            only if flags bit0 set
```

Flags:

| Bit | Mask | Meaning |
|---|---|---|
| 0 | `0x01` | XOR checksum present |
| 1 | `0x02` | 16-bit length; framer also writes protocol version `4` |

Smart Control leaves checksum **off** (`activateXorCheck = false`). Length is **payload length only**, not including the 4-byte GAIA header.

Normal control packets stay under 255 payload bytes, so the short header is:

```
FF 03 00 <payload_len> <vendor_hi> <vendor_lo> <cmd_hi> <cmd_lo> [payload...]
```

Deframer:

1. Hunt for `0xFF`.
2. Read version, flags, length.
3. Read `length + 4` bytes (header + payload).
4. If checksum flag is set, read one more byte and compare XOR of the frame.
5. Unknown flag bits: drop and resync.

BLE writes/notifications skip this wrapper and carry the inner PDU only.

### 3.4 STRING encoding — DUMP

The app serializer writes STRING as UTF-16 code units with `setUint16(..., littleEndian=false)` and sizes it as `2 * length` with **no terminator**.

The app parser finds the first `0x00` **byte**, slices up to that index, and UTF-8-decodes the slice.

Those two paths disagree unless the device actually returns a NUL-terminated UTF-8/ASCII string. Model ID and serial number are GET-only in the control path, so a client can:

1. Send GET with empty payload.
2. On the response, if the bytes look like `00 4D 00 54 ...`, decode UTF-16 BE.
3. If they look like `4D 54 57 34 ... 00`, decode UTF-8/ASCII up to NUL.

**DUMP:** capture `0x1306` (model ID) and `0x0103` (serial) and record the exact bytes.

---

## 4. Session bring-up

Minimum sequence after RFCOMM (or BLE) is up:

1. Optional: `Core_Api_Version` — vendor `0x001D`, cmd `0x0000`. Response: UINT8 major, UINT8 minor.
2. `Versions_GetModelId` — `0x0495:0x1206`. Confirm the device is TW4.
3. `SERVICE_GetSystemReleaseVersion` — `0x0495:0x1201`. UINT16×3 firmware. Choose EQ/audio-mode generation from this.
4. Register Sennheiser notifications. `Tw4Product.setupDevicePropertyEvents` registers features **4, 10, 12, 13, 3, 0, 2, 11**:

```
vendor 0x0495  cmd 0x0007  payload UINT8 feature_id
```

Send one register per feature. Response `0x0107`. Error `0x0187`.

5. If using EQ notifications on firmware ≥ 5.0.0, also register feature **8**.
6. If using find-device (fw ≥ 5.8.17), register **22**. Auracast (fw ≥ 5.13.1) uses **21**. Personalized sound uses **16**. Fit test uses **15**.
7. Read current state: battery `0x0603`, charging `0x0602`, ANC status `0x1A05`, ANC modes `0x1A01`, TH status `0x1805`, TH level `0x1803`, audio mode `0x0804`.

Notification registration is required to receive unsolicited updates. A GET-only client can skip `0x0007`. The macOS GET pass read identity, battery, sound, ANC, Transparent Hearing, EQ, MMI, paired devices, personalization, find-device `0x2C03`, Auracast `0x2A22` / `0x2A25`, and case identity with no registration.

No authentication handshake was found in the TW4 model or product class. Commands are sent in the clear on the bonded link. The live GET pass sent GAIA commands immediately after RFCOMM opened.

Typical timeouts in the model: 6–10 s. Battery uses `send_command_timeout` **9000** ms. Firmware version uses **10000** ms.

Serialize commands: wait for the matching response ID (or error ID) before sending the next command. Notifications can arrive unsolicited after registration.

---

## 5. Worked frames

Get battery over RFCOMM (empty payload):

```
FF 03 00 00  04 95  06 03
```

Expected response shape:

```
FF 03 00 <n>  04 95  07 03  <UINT8 left> <UINT8 right> [<UINT8 case>]
```

Set ANC on, anti-wind off:

```
FF 03 00 02  04 95  1A 00  01 00     # ANC mode 1, state 0
FF 03 00 01  04 95  1A 04  01        # ANC status ON
```

Set Transparent Hearing level 50 (`0x32`):

```
FF 03 00 01  04 95  18 02  32
```

Same commands on BLE omit the `FF 03 00 <len>` prefix.

---

## 6. Battery

### 6.1 Levels — `0x0603`

| Direction | ID | Payload |
|---|---|---|
| Get | `0x0603` | empty |
| Response | `0x0703` | repeating UINT8 |
| Notification | `0x0683` | repeating UINT8 |
| Error | `0x0783` | UINT8 code |

`updateDeviceBatteryIndexes = [0, 1]` (left, right). UI battery object uses `hasCase: true`.

App mapper `mapBatteryValue`:

| Array | Meaning |
|---|---|
| `[L]` | single value, treat as left / combined |
| `[L, R]` | left, right |
| `[L, R, C]` | left, right, case (`hasCase = true`) |

Value `255` means unknown. Heuristic used when charging-status has not been applied:

- `L != 255 && R != 255`: both discharging. If either is `0`, the app copies `max(L, R)` into left.
- `L == 255 && R != 255`: left charging, right discharging.
- `L != 255 && R == 255`: left discharging, right charging.
- Case `255`: case unknown.

`getAllMMIConnectedFromBatteryValue` treats a bud as present when its level is non-zero and not 255. For earbuds it drops the last array element (case) before that check.

**DUMP:** confirm a 3-byte response and the case-byte position. Confirm whether `255` appears only while charging or also when a bud is in the case / disconnected.

### 6.2 Charging — `0x0602`

| Direction | ID | Payload |
|---|---|---|
| Get | `0x0602` | empty |
| Response / ntf | `0x0702` / `0x0682` | UINT8 left, UINT8 right |
| Error | `0x0782` | |

| Value | Meaning |
|---|---|
| 0 | `DISCONNECTED` |
| 1 | `NORMAL_CHARGING` |
| 2 | `CHARGING_COMPLETE` |

The GAIA3 charging mapper sets a bud to CHARGING only when its byte is `1`.

Also available: `GetBatteryTypes` `0x060E` (UINT8 repeating). Not required for a basic client.

| Value | Type |
|---|---|
| 0 | `MIC_POWER` |
| 1 | `VDL` |
| 2 | `VARTA` |
| 3 | `SYNERGY` |
| 4 | `GP` |
| 5 | `MBT` |
| 255 | unknown |

Live GET payload: `05 FF` (`MBT`, unknown).

---

## 7. Noise control (ANC + Transparent Hearing)

TW4 UI buttons: **Off**, **Anti-wind** (`anc_outdoor`), **On**. Transparent Hearing is a separate feature with a slider (`hasTransparentHearingSlider(MTW4) == true`).

### 7.1 ANC status — on/off

| Direction | ID | Payload |
|---|---|---|
| Set | `0x1A04` | UINT8 `0` = off, `1` = on |
| Set response | `0x1B04` | empty |
| Get | `0x1A05` | empty |
| Get response / ntf | `0x1B05` / `0x1A85` | UINT8 activation |
| Error | `0x1B84` / `0x1B85` | |

### 7.2 ANC modes

| Direction | ID | Payload |
|---|---|---|
| Set | `0x1A00` | UINT8 mode, UINT8 state |
| Set response | `0x1B00` | empty |
| Get | `0x1A01` | empty |
| Get response / ntf | `0x1B01` / `0x1A81` | 6 bytes |
| Error | `0x1B80` / `0x1B81` | |

Get/notify layout:

| Byte | Field | Values |
|---|---|---|
| 0 | mode | `1` = anti-wind |
| 1 | state | `0` off, `1` on, `2` auto |
| 2 | mode | `2` = comfort |
| 3 | state | `0` off, `1` on |
| 4 | mode | `3` = adaptive |
| 5 | state | `0` off, `1` on |

Set payload uses mode `1` and state `0` or `1`. The TW4 product only writes anti-wind this way.

### 7.3 Product mapping (`Tw4Product` / GAIA product)

Set:

| UI mode | Commands |
|---|---|
| Anti-wind | `ANC = [1, 1]`, then `ANC_Status = ON` |
| On | `ANC = [1, 0]`, then `ANC_Status = ON` |
| Off | `ANC_Status = OFF` only |

Get:

- `ANC_Status == 0` → Off
- `ANC_Status == 1` and anti-wind state `> 0` → Anti-wind
- `ANC_Status == 1` otherwise → On

Comfort and adaptive bytes are present in the model. The TW4 ANC tile does not expose them as buttons. **DUMP:** read `0x1B01` on a stock device and record bytes 2–5.

### 7.4 Transparent Hearing

Three related properties:

| Property | Set | Get | Response | Notify | Payload |
|---|---|---|---|---|---|
| Mode (pause music on full transparency) | `0x1800` | `0x1801` | `0x1900` / `0x1901` | — | UINT8 `0` off, `1` on |
| Status | `0x1804` | `0x1805` | `0x1904` / `0x1905` | `0x1885` | UINT8 `0` off, `1` on |
| Level | `0x1802` | `0x1803` | `0x1902` / `0x1903` | `0x1883` | UINT8 |

App default when constructing the feature: `{ on: true, keepMusicPlaying: false, value: 50 }`.

Set path in the product mapper:

```
TransparentHearing_Status = on ? 1 : 0
if pauseOnFullTransparency is set:
    TransparentHearingMode = pause ? 1 : 0
if value is truthy:
    TransparentHearing = value
```

Because the official app skips `setValue` when `value` is `0`, a custom client should still be able to send `0`. **DUMP:** confirm the legal range. Likely `0..100`. UI default `50` is the strongest hint.

Get path for the slider feature returns `TransparentHearing.value` as-is.

`0x1800` / `0x1801` is **pause-on-full-transparency**, not the on/off switch. On/off is `0x1804` / `0x1805`.

There is no TW4 command pair `0x1A02` / `0x1A03`.

---

## 8. Equalizer and audio mode

Firmware gate:

| Firmware | EQ feature | Audio mode feature | Sound personalization |
|---|---|---|---|
| `< 5.0.0` | `user-eq-1` (Gen1) | `audio-mode-1` | `sound-personalization-1` |
| `≥ 5.0.0` | `user-eq-2` (Gen2) | `audio-mode-2` | `sound-personalization-2` |

`Eq5Band_Gen1_MinFwVersion` is `0.0.0`. Always read firmware first.

User EQ is applied when audio mode is `USEREQ` (`1`).

### 8.1 Audio mode — `0x0803` / `0x0804`

Payload is **UINT16** mode.

| Firmware | Map |
|---|---|
| Gen1 `< 5.0.0` | `USEREQ=1`, `SPEECHMODE=2`, `FLAT=3` |
| Gen2 `≥ 5.0.0` | `OFF=0`, `USEREQ=1`, `SPEECHMODE=2`, `PERSONALIZED_SOUND=3` |

| Direction | ID |
|---|---|
| Set | `0x0803` |
| Set response | `0x0903` |
| Get | `0x0804` |
| Get response | `0x0904` |
| Notify (Gen2 always; Gen1 event also lists `0x0884`) | `0x0884` |

TW4 product tiles include bass boost (`locksEQ: false`) and podcast (`locksEQ: true`) as EQ settings, not as extra GAIA audio-mode values.

### 8.2 Gen1 EQ (`user-eq-1`, fw `< 5.0.0`)

TW4 Gen1 constants from `bundle.js`:

| Constant | Value |
|---|---|
| minGain / maxGain | `-6` / `+6` dB |
| bassBoost | `[4, 1.5, 0, 0, 0]` |
| loudnessWeights | `[-28.4, -10.6, -3.7, -3.6, -13.9]` |
| maxHeadroom | `[3, 3, 3, 3, 3]` |
| qFactor | `[0.5, 1/√2, 1/√2, 1/√2]` |
| band labels | 63 Hz, 250 Hz, 1 kHz, 4 kHz, 8 kHz |
| shelf frequencies in `bandConfiguration[1..4]` | `90, 325, 1500, 6500` |

Commands:

| Name | ID | Payload |
|---|---|---|
| Set custom EQ group | `0x1002` | repeating INT16 |
| Set response | `0x1102` | empty |
| Get custom EQ group | `0x1003` | repeating INT16 param IDs |
| Get response | `0x1103` | repeating INT16 |
| Set knob | `0x1004` | UINT16 index, UINT16 value |
| Get knob | `0x1005` | UINT16 index → UINT16 value |
| Set level shift | `0x1006` | INT8 centibel |
| Get level shift | `0x1007` | INT8 centibel |

**Important:** on Gen2 firmware, `0x1002` is **Get slider gain**, not Set custom EQ. Never send a Gen1 `0x1002` blob to firmware ≥ 5.0.0.

Gen1 set payload built by `generateCommandParamsFromGainConfiguration`:

```
[
  17,
  0x0101,  60 * masterGain,
  0x0110,  11,
  0x0111,  3 * 90,
  0x0112,  60 * shelfGain[0],
  0x0113,  4096 * qFactor[0],
  0x0120,  11,
  0x0121,  3 * 325,
  0x0122,  60 * shelfGain[1],
  0x0123,  4096 * qFactor[1],
  0x0130,  11,
  0x0131,  3 * 1500,
  0x0132,  60 * shelfGain[2],
  0x0133,  4096 * qFactor[2],
  0x0140,  11,
  0x0141,  3 * 6500,
  0x0142,  60 * shelfGain[3],
  0x0143,  4096 * qFactor[3],
  0
]
```

Numeric form:

```
[17, 257, 60*master, 272, 11, 273, 270, 274, 60*g0, 275, 2048,
 288, 11, 289, 975, 290, 60*g1, 291, 2896,
 304, 11, 305, 4500, 306, 60*g2, 307, 2896,
 320, 11, 321, 19500, 322, 60*g3, 323, 2896,
 0]
```

`qFactor[0] = 0.5` → `4096 * 0.5 = 2048`. Other Q values `1/√2` → `≈ 2896`.

Refresh helpers in the same class:

- gains: `[5, 257, 0, 274, 0, 290, 0, 306, 0, 322, 0]`
- filter types: `[4, 272, 0, 288, 0, 304, 0, 320, 0]`

The app converts UI band gains into master + shelf gains with bass-boost, loudness compensation, and clipping prevention (`getGainConfiguration`). A first client can:

1. Keep the conversion if matching Smart Control curves matters.
2. Or, on Gen1 only, send a previously captured `0x1002` payload from a dump.

Knob Y encoding (`EqKnobValuesCoder`) packs three normalized gains into X/Y UINT16s and sets `bitMaskNewStorage = 16384` and optionally `bitMaskBassBoost = 4096`. Level shift sent on `0x1006` is `INT8(10 * levelShift)`.

### 8.3 Gen2 EQ (`user-eq-2`, fw `≥ 5.0.0`)

Gen2 parameters for TW4: min/max `±6`, same band labels and frequencies as Gen1.

| Name | ID | Payload |
|---|---|---|
| Get configuration | `0x1000` | empty |
| Config response | `0x1100` | UINT8 bands, INT8 minRange, INT8 maxRange, UINT8 selectablePreset, UINT8 userPresets |
| Set slider gain | `0x1001` | UINT8 bandIndex, INT8 gain in **centibel** |
| Set response | `0x1101` | empty |
| Get slider gain | `0x1002` | UINT8 bandIndex |
| Get response | `0x1102` | INT8 gain in centibel |
| Gain notification | `0x1082` | repeating INT8 centibel, 5 bands |
| Set submode | `0x1008` | UINT8 bitmask |
| Get submode | `0x1009` | empty |
| Submode response / ntf | `0x1109` / `0x1089` | UINT8 bitmask |

App scaling:

- Set: `gain_centibel = 10 * ui_dB` (so `+6.0 dB` → `60`)
- Get: `ui_dB = device_gain / 10`
- Submode: `bassBoostEnabled = (submode == 1)`

Band index is `0..4` for 63 / 250 / 1k / 4k / 8k.

Register feature 8 to receive `0x1082` and `0x1089`.

### 8.4 Factory presets

TW4 reuses `mtw3_5BandEqPresets` (dB, bands 63 / 250 / 1k / 4k / 8k):

| Preset | Gains |
|---|---|
| Rock | `[-2.5, 0.5, 2.5, -0.5, -3.5]` |
| Pop | `[0, -2.5, 0, 2.5, -1]` |
| Dance | `[3, -1, -2, 0, 1]` |
| Hip-Hop | `[2.5, 1.5, -1.5, -1.5, -1.5]` |
| Classical | `[-3.5, -1.5, 0, 1.5, 0.5]` |
| Movie | `[-3, -1, 0, 1, -4]` |
| Jazz | `[-4, 0, 1, 3, -1]` |

Neutral is all zeros. On Gen2, send each band as `0x1001 [index, 10*dB]`. On Gen1, run the gains through the Gen1 converter, then `0x1002`.

---

## 9. Other product controls

All of these use vendor `0x0495` unless noted. Response / notify / error follow the `| 0x0100` / `| 0x0080` / `| 0x0180` rule.

### 9.1 Sound / connection

| Function | Set | Get | Payload | Notes |
|---|---|---|---|---|
| Codec in use | — | `0x0800` | UINT8 | ntf `0x0880`. Map below |
| Sample rate | — | `0x081A` | UINT32 | fw ≥ `3.12.0`, ntf `0x089A` |
| Sidetone | `0x0805` | `0x0806` | UINT8 | JSON says `0..2`. TW4 fw ≥ `5.3.0` UI slider max is **3**. **DUMP** |
| Low latency | `0x0817` | `0x0818` | UINT8 0/1 | ntf `0x0898` |
| aptX Lossless | `0x0407` | `0x0408` | UINT8 0/1 | fw ≥ `5.0.16` |
| BT compatibility | `0x0405` | `0x0406` | UINT8 | `0` better audio, `1` better compatibility |
| Smart pause | `0x080C` | `0x080D` | UINT8 0/1 | |
| Auto accept call | `0x080A` | `0x080B` | UINT8 0/1 | |
| Eco mode | `0x0608` | `0x0609` | UINT8 0/1 | |
| Battery protection | `0x060A` | `0x060B` | UINT8 0/1 | |

Codec map (`0x0800`):

| Value | Codec |
|---|---|
| 0 | SBC |
| 1 | AAC |
| 2 | aptX |
| 3 | aptX-LL |
| 4 | MP3 |
| 5 | aptX-HD |
| 6 | Faststream |
| 7 | LHDC |
| 8 | aptX Adaptive |
| 9 | aptX Lossless |
| 10 | LC3 |
| 255 | unknown / empty |

### 9.2 Prompts, wear, power

| Function | Set | Get | Payload |
|---|---|---|---|
| Audio prompt mode | `0x0801` | `0x0802` | UINT8 `0` tone+voice off, `1` tone on, `2` tone+voice on |
| Prompt language | (set cmd missing in model dump) | `0x0807` | UINT8 `0` EN … `7` KO |
| Auto lock / touch lock | `0x1606` | `0x1607` | UINT8 `0` off, `1` on. ntf `0x1687` |
| Auto-off timer | `0x0600` | `0x0601` | set: UINT8 timer id + UINT16 seconds. Timer `0` = power-off, `1` = limbo. Live GET `0x0601 [00]` succeeded. Live GET `0x0601 [01]` returned invalid parameter `0x05`. |
| Physical state | — | `0x0402` | UINT8 left, UINT8 right. ntf `0x0482` |
| Reboot | `0x060F` | — | empty. fw ≥ `5.3.0` |
| Factory reset | `0x0040` | — | empty. App also deletes bonding |

Physical state map: `0` unknown, `1` in case, `2` not on head, `3` on head.

Prompt languages: English 0, German 1, French 2, Spanish 3, Chinese 4, Japanese 5, Russian 6, Korean 7.

### 9.3 Touch / MMI

| Function | ID | Payload |
|---|---|---|
| Set config | `0x1600` | UINT8 button, UINT8 pattern, UINT8 function |
| Get config | `0x1601` | UINT8 button, UINT8 pattern → + UINT8 function |
| Restore default | `0x1604` | empty |
| Is default | `0x1605` | BOOL |
| Button activity ntf | `0x168A` | UINT8 button, UINT8 pattern. fw ≥ `5.8.32` |

Buttons: `0` right, `1` left.

Patterns in the model: `0` repeat, `1` tap, `2` double tap, `3` triple tap, `4` long press, `5` long-press release, `6` very long, `7` very-long release, `8` very-very long, `9` very-very-long release.

Live TW4 GET accepted the onboarding gestures: patterns `1` tap, `2` double tap, `3` triple tap, and `4` hold, on buttons `0` right and `1` left. GET `0x1601 [00 00]` returned error `0x1781` status `0x05`. Patterns `5...9` were not queried.

Functions: `0` none, `1` play/pause, `2` next, `3` previous, `4` vol+, `5` vol−, `6` transparent hearing, `7` voice assistant, `0x80` accept call, `0x81` reject call, `0xF0–0xFF` custom.

TW4 default onboarding gestures:

| Gesture | Left | Right |
|---|---|---|
| 1 tap | Transparent Hearing | Play/pause |
| 2 tap | Previous | Next |
| 3 tap | ANC | Voice assistant |
| Hold | Volume down | Volume up |

TW4 assignable actions: none, play/pause, next, previous, voice assistant, volume up/down (long press), ANC, Transparent Hearing, toggle lock (triple / long press).

### 9.4 Paired-device list

Start index `0`. App may disconnect its own phone (`pairedDevicesDisconnectOwnDevice: true`).

| Function | ID | Payload |
|---|---|---|
| List size | `0x1400` | → UINT16 count |
| Device info | `0x1401` | UINT8 index → index, priority, status, STRING name |
| Connect | `0x1402` | UINT8 index |
| Disconnect | `0x1403` | UINT8 index |
| Connection status | `0x1404` | UINT8 index → index, status. ntf `0x1484` |
| Delete entry | `0x1405` | UINT8 index |
| Delete list | `0x1406` | empty |
| Own index | `0x1407` | → UINT8 |
| Max connections | `0x1409` | → UINT8 |
| Connection refresh ntf | `0x148C` | empty |

### 9.5 Find device (fw ≥ 5.8.17)

Register feature 22 to receive ringing notifications. GET `0x2C03` answered on the live pass with no registration.

| Function | ID | Payload |
|---|---|---|
| Ring both | `0x2C00` | empty |
| Stop | `0x2C01` | empty |
| Ring one side | `0x2C02` | UINT8 `0` right, `1` left |
| Is ringing | `0x2C03` | UINT8 side |
| Ringing ntf | `0x2C83` | UINT8 ringing, UINT8 side |

### 9.6 Fit test

Register feature 15.

| Function | ID |
|---|---|
| Start fit check | `0x1E00` |
| Fit result ntf | `0x1E80` UINT8 left, UINT8 right |
| Check precondition | `0x1E01` |
| Precondition ntf | `0x1E81` UINT8 left, UINT8 right |

### 9.7 Sound personalization

Register feature 16. Mode map changes at firmware 5.0.0. Threshold / ratio / gains commands stay the same.

| Function | Set | Get |
|---|---|---|
| Mode | `0x2000` UINT8 | `0x2001` |
| Threshold | `0x2002` REAL32×6 | `0x2003` |
| Ratio | `0x2004` REAL32×6 | `0x2005` |
| Gains | `0x2006` REAL32×3 + UINT8 x + UINT8 y | `0x2007` |
| Reset | `0x2009` | — |
| Timeout ntf | `0x2088` | — |

Gen1 mode: `0` not parameterized, `1` disabled, `2` standby, `3` enabled, `4` calibrating.  
Gen2 mode: `0` not parameterized, `1` calibrating, `2` calibrated, `3` activation inhibited.

A first control client can skip personalization.

### 9.8 Auracast (fw ≥ 5.13.1)

Register feature 21 to receive Auracast notifications. Commands live in `0x2Axx`. GET `0x2A22` and `0x2A25` answered on the live pass with no registration. Not required for basic control. Scan interval on `0x2A23` is UINT16 seconds `1..1200`.

### 9.9 Identity / versions

| Function | Vendor | Get | Response payload |
|---|---|---|---|
| GAIA API version | `0x001D` | `0x0000` | UINT8 major, UINT8 minor |
| Serial number | `0x001D` | `0x0003` | STRING |
| HW revision | `0x0495` | `0x1200` | UINT16 left, UINT16 right |
| System release | `0x0495` | `0x1201` | UINT16 major, minor, patch |
| Firmware versions TW | `0x0495` | `0x1202` | UINT8×6 |
| Case HW | `0x0495` | `0x1203` | UINT8 major, minor, patch |
| Case SW | `0x0495` | `0x1204` | UINT8 major, minor, patch |
| Case serial | `0x0495` | `0x1205` | UINT32 |
| Model ID | `0x0495` | `0x1206` | STRING |
| Primary side | `0x0495` | `0x0041` | UINT8 `0` both, `1` left, `2` right |

### 9.10 Qualcomm core (optional)

| Function | ID |
|---|---|
| Supported features | `0x0001` / next `0x0002` |
| Register notification | `0x0007` |
| Transport info | `0x000C` |
| Set transport parameter | `0x000D` |

Voice UI (vendor `0x001D`) is present in `tw4.json`: selected assistant get `0x0600` / set `0x0601`; supported `0x0602`. Map: NONE 0, GOOGLE 2, AMAZON 3.

Live GET `0x001D:0x0600` returned error ID `0x0780` with payload `00`. `Tw4Product` settings omit Alexa. TW4 MMI action `7` is the phone voice assistant, which is a separate feature. Skip Voice UI on current TW4 firmware.

---

## 10. Commands to leave alone in a first client

These exist in `tw4.json` and can brick, reboot, or start DFU:

- `0x0200` enter DFU, `0x0201` set upgrade file size
- Qualcomm upgrade tunnel `0x0C00`–`0x0C80` (`vendor 0x001D`)
- `0x0040` factory reset
- `0x060F` reboot
- `0x1406` delete entire paired-device list
- Debug / panic log `0x0803` / `0x0804` (`vendor 0x001D`), smart-pause calibration `0x080F`

OTA parameters in the model (not needed for control): min device battery 20%, max PDU 134, reconnect wait 8000 ms, reboot timeout 60000 ms.

---

## 11. Suggested macOS client shape

```
pair A2DP
open RFCOMM A2129FF3-081B-4C45-8AFE-469D9C4842EC
send framed 0x1206, 0x1201
register features 0,2,3,4,10,11,12,13  (+8 if fw>=5)
poll or subscribe:
  battery 0x0603 / 0x0602
  ANC 0x1A05 + 0x1A01
  TH  0x1805 + 0x1803
  audio mode 0x0804
  EQ gen1 0x1003 or gen2 0x1000 + 0x1002 per band
apply:
  ANC / TH / EQ / toggles from the tables above
keep one in-flight command
treat ntf IDs as state updates
```

IOBluetooth notes:

- The earbuds must already be paired.
- Open RFCOMM by SDP UUID, not by guessing a channel.
- On this Mac, use the cached SDP record for that UUID first. A live `performSDPQuery` can start successfully and still never call `sdpQueryComplete`.
- Read is a byte stream: run the `FF` deframer, do not assume one `read()` equals one frame.
- If RFCOMM fails, fall back to CoreBluetooth service `FCFE`, notify `…3C`, write `…3B`.

A minimal useful feature set: battery, ANC on/off/anti-wind, Transparent Hearing on/off/level, Gen2 EQ if firmware ≥ 5.0.0.

---

## 12. Dump cross-check list

Capture Smart Control while it connects and while you toggle each control. For every item, record direction, transport, and full hex.

### Transport

- [x] Classic SDP UUID and RFCOMM channel — UUID present in cache; channel 12 on this device at capture time
- [x] First bytes on the RFCOMM socket — framed `FF 03 00 …`
- [x] Whether checksum byte is present — checksum off
- [ ] BLE advertisement: `FCFE` and/or `FDCE`
- [ ] GATT write type on `6333133B`
- [ ] Notify UUID (`6333133C` expected)
- [ ] Negotiated MTU

### Session

- [ ] Exact order of first commands after connect
- [ ] Register-notification vendor (`0x0495` vs `0x001D`) and feature ID list
- [ ] Whether feature 8 is registered on current firmware
- [x] Any auth / bonding bytes before GAIA commands — none; GET commands ran immediately after RFCOMM open

### Identity / firmware

- [ ] `0x1306` model-ID bytes (UTF-8+NUL vs UTF-16)
- [ ] `0x1301` firmware as three UINT16s
- [ ] `0x1302` 6-byte firmware blob, if sent

### Battery

- [ ] `0x0703` length: 2 or 3 bytes
- [ ] Values while both buds out, one in case, both charging
- [ ] Whether `255` appears, and on which index
- [ ] `0x0702` charging bytes in the same states

### ANC / Transparent Hearing

- [ ] Button Off: `0x1A04` payload
- [ ] Button On: `0x1A00` then `0x1A04`, payloads
- [ ] Button Anti-wind: `0x1A00 [1,1]` then `0x1A04 [1]`
- [ ] `0x1B01` six mode bytes in each UI state
- [ ] TH on/off uses `0x1804`/`0x1805`
- [ ] TH slider uses `0x1802`/`0x1803`; min/max/default
- [ ] Whether `0x1800` changes when “pause music” is toggled
- [ ] Confirm `0x1A02` / `0x1A03` never appear

### EQ

- [x] Firmware `< 5.0.0` or `≥ 5.0.0` — live firmware passed the `>= 5.13.1` gate, so Gen2
- [ ] If Gen2: `0x1100` bands/min/max; `0x1001` centibel; `0x1002` is GET
- [ ] If Gen1: `0x1002` INT16 blob matching the table in §8.2
- [ ] Audio mode UINT16 values actually used
- [ ] One factory preset round-trip

### Strings / sidetone

- [ ] Serial `0x0103` encoding
- [ ] Paired-device name encoding in `0x1501`
- [ ] Sidetone max: 2 or 3 on fw ≥ 5.3.0

### Negative checks

- [x] No unexpected vendor other than `0x0495` / `0x001D`
- [x] No extra RFCOMM UUID required for basic control

When the dump is available, compare it against this file and correct any **DUMP** item before treating the client as finished.

---

## 13. Live GET findings (macOS, 2026-12-20)

Read-only pass from `MTW4-MacOS` against a paired `MOMENTUM TW 4`. No SET commands. No notification registration. Firmware passed `>= 5.13.1`. The property table filled after the catalog skipped the rejected GETs below.

| Observation | Result |
|---|---|
| Cached SDP UUID `A2129FF3-081B-4C45-8AFE-469D9C4842EC` | Present; service name GAIA; RFCOMM channel 12 at capture time |
| Live `performSDPQuery` | Start status 0; `sdpQueryComplete` never arrived |
| Framing | `FF 03 00`, checksum off |
| Battery types `0x060E` | `05 FF` = `MBT`, unknown |
| Timer GET `0x0601 [00]` | Succeeded |
| Timer GET `0x0601 [01]` | Error `0x05` invalid parameter |
| MMI GET `0x1601` patterns `1...4`, buttons `0/1` | Succeeded |
| MMI GET `0x1601 [00 00]` | Error `04 95 17 81 05` |
| Voice UI GET `0x001D:0x0600` | Error `0x0780`, payload `00` |
| Find-device `0x2C03`, Auracast `0x2A22` / `0x2A25` | Succeeded with no `0x0007` |
| Case `0x1203` / `0x1204` / `0x1205` | Succeeded on this pass |

Still uncopied from the successful table: exact firmware, model-ID bytes, STRING encoding, battery `0x0703` length, EQ min/max units, sidetone value, and SDP cache after a Bluetooth restart.
