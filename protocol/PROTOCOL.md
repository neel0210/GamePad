# PokePad Remote Binary Protocol (v1)

Version: `1`  
Byte Order: **Big-Endian (Network Byte Order)** for all multi-byte fields.

---

## 1. Transport Mapping

| Channel | ID | WiFi Transport | Bluetooth Transport | Reliability |
|---|---|---|---|---|
| `CONTROL` | `0x01` | TCP (4-byte length-prefixed frames) | BLE GATT Control Characteristic (chunked if > ATT MTU) | Reliable, Ordered |
| `INPUT` | `0x02` | UDP (1 packet = 1 datagram) | BLE GATT Input Characteristic (Write Without Response) / RFCOMM | Unreliable, Latest-wins |
| `VIDEO` | `0x03` | UDP (fragmented ≤ 1200B MTU) | Optional low-fps JPEG preview over BLE/RFCOMM only | Unreliable, Frame-paced |
| `AUDIO` | `0x04` | UDP (1 Opus frame = 1 datagram) | **Not supported in BT-only mode** | Unreliable, Low-latency |

> **Bluetooth Limitation Notice:** Bluetooth Classic / BLE bandwidth cannot sustain 60 fps H.264 video + 48 kHz audio. In **Bluetooth-only mode**, PokePad Remote operates as **Input-Only** (with an optional low-fps JPEG preview) and surfaces this clearly in the Android & macOS UI.

### TCP Control Framing (WiFi)
Each `CONTROL` frame on TCP is prefixed with a 4-byte unsigned big-endian integer `frameLen`, followed by `frameLen` bytes (the 24-byte packet header + payload + optional 16-byte AEAD tag).

---

## 2. Common Packet Header (24 Bytes)

Every packet on every channel begins with this fixed 24-byte header:

```text
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|         magic (0x504B)        |  version (1)  |    channel    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|    msgType    |     flags     |                               |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+                               +
|                     sequence (uint64, 8B)                     |
+                               +-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                               |                               |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+                               +
|                   timestampUs (uint64, 8B)                    |
+                               +-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                               |       payloadLen (uint16)     |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

| Offset | Size | Field | Description |
|---|---|---|---|
| `0` | 2B | `magic` | Fixed `0x504B` (`"PK"`) |
| `2` | 1B | `version` | Protocol version (`0x01`) |
| `3` | 1B | `channel` | `0x01`=CONTROL, `0x02`=INPUT, `0x03`=VIDEO, `0x04`=AUDIO |
| `4` | 1B | `msgType` | Channel-specific message type |
| `5` | 1B | `flags` | `bit 0`: Encrypted (`1`), `bit 1`: Keyframe/Sync, `bit 2`: Fragmented, `bit 3`: AckRequested |
| `6` | 8B | `sequence` | Monotonic per-channel `uint64` sequence number |
| `14` | 8B | `timestampUs` | Sender monotonic clock in microseconds (`uint64`) |
| `22` | 2B | `payloadLen` | Plaintext payload byte length (`uint16`, `0..65535`) |

### Encryption Envelope (`flags & 0x01 == 1`)
- **Cipher:** `ChaCha20-Poly1305` (256-bit session key).
- **AAD:** Exact 24-byte packet header (`bytes[0..23]`).
- **Nonce (12 bytes):** `channel (1B) || direction (1B: 0x01=Phone→Mac, 0x02=Mac→Phone) || 0x0000 (2B) || sequence (8B BE)`.
- **Wire Layout:** `[24B Header] [Ciphertext (payloadLen bytes)] [Poly1305 Tag (16 bytes)]`.

---

## 3. Channel Message Specifications

### 3.1 CONTROL (`0x01`)
| `msgType` | Name | Payload Format | Notes |
|---|---|---|---|
| `0x01` | `HELLO` | UTF-8 JSON | `{deviceId, deviceName, platform, appVersion, capabilities}` |
| `0x02` | `PAIR_REQUEST` | Binary / JSON | Ephemeral X25519 public key (32B) + device metadata |
| `0x03` | `PAIR_CHALLENGE` | Binary | Host X25519 pubkey (32B) + 16B salt + 32B HMAC |
| `0x04` | `PAIR_VERIFY` | Binary | 32B client HMAC proof (bound to 6-digit PIN) |
| `0x05` | `PAIR_RESULT` | Binary | `status (1B: 0=OK, 1=BAD_PIN, 2=REJECTED)` + `deviceIdLen (1B)` + `deviceId` |
| `0x06` | `CLOCK_SYNC_PING` | Binary (8B) | `t1 (uint64)` client send timestamp in µs |
| `0x07` | `CLOCK_SYNC_PONG` | Binary (24B) | `t1 (uint64)` + `t2 (uint64)` host recv µs + `t3 (uint64)` host send µs |
| `0x08` | `SETTINGS_UPDATE` | UTF-8 JSON | `{targetFps, width, height, bitrateKbps, captureMode, audioEnabled}` |
| `0x09` | `PROFILE_SWITCH` | UTF-8 JSON | `{profileId, consoleType, keyMap}` |
| `0x0A` | `APP_LAUNCH` | UTF-8 JSON | `{emulatorId, romPath}` |
| `0x0B` | `HEARTBEAT` | Binary (8B) | `uptimeMs (uint64)` |
| `0x0C` | `DISCONNECT` | Binary (1B) | `reason (uint8: 0=USER, 1=TIMEOUT, 2=REVOKED, 3=ERROR)` |
| `0x0D` | `KEYFRAME_REQUEST` | Binary (4B) | `lastGoodFrameId (uint32)` |

#### Clock-Sync RTT Calculation
Client sends `CLOCK_SYNC_PING(t1)`. Host replies `CLOCK_SYNC_PONG(t1, t2, t3)`. Client records receive time `t4`.
- `RTT = (t4 - t1) - (t3 - t2)`
- `ClockOffset = ((t2 - t1) + (t3 - t4)) / 2`

---

### 3.2 INPUT (`0x02`)

#### `0x01` `GAMEPAD_STATE` (16 Bytes Fixed)
```text
Offset  Size  Type    Field
0       4B    uint32  buttons (bitmask)
4       2B    int16   leftStickX  (-32768..32767)
6       2B    int16   leftStickY  (-32768..32767)
8       2B    int16   rightStickX (-32768..32767)
10      2B    int16   rightStickY (-32768..32767)
12      1B    uint8   leftTrigger (0..255)
13      1B    uint8   rightTrigger (0..255)
14      2B    uint16  specialFlags (bit 0=FastForward, bit 1=TurboA, bit 2=AutoRun)
```
Button Bitmask (`buttons`):
- `bit 0`: A | `bit 1`: B | `bit 2`: X | `bit 3`: Y
- `bit 4`: L | `bit 5`: R | `bit 6`: ZL | `bit 7`: ZR
- `bit 8`: Start | `bit 9`: Select | `bit 10`: Home
- `bit 11`: D-Pad Up | `bit 12`: D-Pad Down | `bit 13`: D-Pad Left | `bit 14`: D-Pad Right
- `bit 15`: L3 | `bit 16`: R3
- `bit 17`: Save State | `bit 18`: Load State | `bit 19`: Screenshot | `bit 20`: Menu

#### `0x02` `TOUCH_EVENT` (6 Bytes Fixed — NDS Bottom Screen / Trackpad)
```text
Offset  Size  Type    Field
0       1B    uint8   action (0=DOWN, 1=MOVE, 2=UP, 3=CANCEL)
1       1B    uint8   pointerId
2       2B    uint16  xNorm (0..65535 normalized to screen width)
4       2B    uint16  yNorm (0..65535 normalized to screen height)
```

#### `0x03` `MOUSE_EVENT` (10 Bytes Fixed)
```text
Offset  Size  Type    Field
0       1B    uint8   action (0=MOVE_REL, 1=BTN_DOWN, 2=BTN_UP, 3=SCROLL)
1       1B    uint8   button (0=none, 1=left, 2=right, 3=middle)
2       2B    int16   dx
4       2B    int16   dy
6       2B    int16   scrollX
8       2B    int16   scrollY
```

#### `0x04` `KEY_EVENT` (4 Bytes Fixed)
```text
Offset  Size  Type    Field
0       1B    uint8   action (0=DOWN, 1=UP)
1       1B    uint8   modifiers (bit 0=Shift, bit 1=Ctrl, bit 2=Option, bit 3=Command)
2       2B    uint16  keyCode (macOS virtual key code)
```

---

### 3.3 VIDEO (`0x03`)
- `0x01` `H264_NAL_CHUNK`
- `0x02` `HEVC_NAL_CHUNK`
- `0x03` `JPEG_PREVIEW_CHUNK` (BT low-fps preview fallback)

Sub-header (14 Bytes) + fragment bytes (≤ 1180 bytes per UDP datagram):
```text
Offset  Size  Type    Field
0       4B    uint32  frameId
4       2B    uint16  chunkIndex (0-based)
6       2B    uint16  chunkCount (>= 1)
8       1B    uint8   codecFlags (bit 0=Keyframe/IDR, bit 1=CodecConfig SPS/PPS)
9       1B    uint8   reserved (0)
10      2B    uint16  width
12      2B    uint16  height
14      N B   bytes   NAL / JPEG fragment
```

---

### 3.4 AUDIO (`0x04`)
- `0x01` `OPUS_FRAME`

Sub-header (6 Bytes) + Opus packet bytes:
```text
Offset  Size  Type    Field
0       2B    uint16  sampleRateDiv100 (e.g., 480 = 48000 Hz)
2       1B    uint8   channels (1 or 2)
3       1B    uint8   frameDurationMs (10 or 20)
4       2B    uint16  reserved (0)
6       N B   bytes   Opus encoded frame
```

---

## 4. Byte-Level Examples

### Example 1: Unencrypted `GAMEPAD_STATE` (A + D-Pad Right pressed)
- Header (24B):
  `50 4B` (`"PK"`) `01` (v1) `02` (INPUT) `01` (`GAMEPAD_STATE`) `00` (flags)
  `00 00 00 00 00 00 00 2A` (seq = 42)
  `00 00 00 00 05 F5 E1 00` (ts = 100,000,000 µs)
  `00 10` (payloadLen = 16)
- Payload (16B):
  `00 00 40 01` (`buttons = (1 << 0) | (1 << 14) = 0x4001`)
  `00 00 00 00 00 00 00 00` (sticks = 0)
  `00 00` (triggers = 0)
  `00 00` (specialFlags = 0)

### Example 2: `CLOCK_SYNC_PING` (`t1 = 1234567890`)
- Header (24B):
  `50 4B 01 01 06 01` (CONTROL, `CLOCK_SYNC_PING`, encrypted=1)
  `00 00 00 00 00 00 00 01` (seq = 1)
  `00 00 00 00 49 96 02 D2` (ts = 1234567890)
  `00 08` (payloadLen = 8)
- Plaintext Payload (8B):
  `00 00 00 00 49 96 02 D2` (`t1 = 1234567890`)
- On wire: `[24B Header] [8B Ciphertext] [16B Poly1305 Tag]` = 48 bytes (+ 4B TCP length prefix `00 00 00 30` = 52 bytes).
