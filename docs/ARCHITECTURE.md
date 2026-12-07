# PokePad Remote — Architecture

## 1. System Overview & Targets

PokePad Remote streams a macOS emulator window (or display/region) and its audio to an Android phone while forwarding low-latency gamepad, touch, keyboard, and mouse events back to macOS.

| Metric | Target |
|---|---|
| Input-to-action latency (WiFi) | `< 40 ms` |
| Input-to-action latency (Bluetooth) | `< 60 ms` |
| Video frame rate | `60 fps` |
| Video resolution | `720p` default, `1080p` optional |
| Video codec | H.264 Low-Latency (no B-frames), HEVC optional |
| Audio codec | Opus (48 kHz stereo) |

---

## 2. Data Flow

```mermaid
flowchart LR
    subgraph Android["Android Client (Kotlin / Compose)"]
        UI["Gamepad & Touch UI\n(Compose + Physical Pad)"]
        IN_ENC["Input Serializer\n+ AEAD Encrypt"]
        NET_A["Transport Layer\n(UDP / TCP / BLE / RFCOMM)"]
        VID_DEC["MediaCodec\n(H.264 -> SurfaceView)"]
        AUD_DEC["Opus Decoder\n-> AudioTrack"]

        UI --> IN_ENC --> NET_A
        NET_A --> VID_DEC
        NET_A --> AUD_DEC
    end

    subgraph Mac["macOS Host (Swift / SwiftUI)"]
        NET_M["Transport Layer\n(NWConnection / CoreBluetooth)"]
        IN_DEC["AEAD Decrypt\n+ Key Mapper"]
        CGE["CGEvent Injector\n(Keyboard / Mouse)"]
        SCK["ScreenCaptureKit\n(Window / Display + Audio)"]
        VT["VideoToolbox\n(H.264 HW Encode)"]
        OPUS["Opus Encoder"]

        NET_M --> IN_DEC --> CGE
        SCK --> VT --> NET_M
        SCK --> OPUS --> NET_M
    end

    NET_A <-->|"WiFi: TCP Control + UDP Media/Input\nBT: BLE GATT / RFCOMM Input-Only"| NET_M
```

### Channel Separation
1. **CONTROL (Reliable — TCP over WiFi, BLE Control Characteristic over BT):** Pairing handshake, capability negotiation, settings updates, heartbeat/clock-sync, emulator launch, profile switching.
2. **INPUT (Unreliable / Low-Latency — UDP over WiFi, BLE GATT / RFCOMM over BT):** Gamepad bitmask, analog axes, NDS touch coordinates, mouse/keyboard events, macro triggers. Sent immediately on state change with monotonic sequence numbers.
3. **VIDEO (Host → Phone — UDP over WiFi; optional low-fps JPEG over BT):** Fragmented NAL units with frame IDs, timestamps, and keyframe request/recovery.
4. **AUDIO (Host → Phone — UDP over WiFi):** 10–20 ms Opus frames for synchronized low-latency playback.

---

## 3. Threading Model

### macOS Host (`/mac-host`)
- **MainActor (UI Thread):** SwiftUI menu bar popover, status indicators, permissions onboarding, settings. Never blocks on I/O or encoding.
- **Capture Queue (`.userInteractive`):** Receives `CMSampleBuffer` video and audio callbacks from `SCStream`. Drops frames if encoder backpressure occurs rather than queuing.
- **Encode Queue (VideoToolbox / Opus):** Hardware H.264 compression (`kVTCompressionPropertyKey_RealTime = true`, zero B-frames) and Opus encoding; outputs directly into pre-allocated packet buffers.
- **Network I/O Queue (`NWListener` / `NWConnection`):** Handles TCP control framing, UDP datagram TX/RX, encryption/decryption, and Bonjour/mDNS advertisement.
- **Input Injection Queue (`.userInteractive`):** Deserializes authenticated input packets, maps virtual gamepad state to emulator key bindings, and posts `CGEvent`s.
- **Bluetooth Queue (`CBPeripheralManager`):** Dedicated CoreBluetooth dispatch queue for BLE advertising and GATT read/write/notify operations.

### Android Client (`/android-app`)
- **Main Thread:** Jetpack Compose UI, gamepad overlay rendering, and 5+ pointer multitouch dispatch. Touch events serialize directly into pre-allocated byte buffers without allocations on the hot path.
- **Network I/O Threads (`Dispatchers.IO` / Dedicated Datagram Socket Thread):** Non-blocking UDP receive loop for video/audio, UDP send for input, TCP/WebSocket control loop, and BLE GATT / RFCOMM callbacks.
- **Video Decode Thread (`MediaCodec` Async Callback / `SurfaceView`):** Feeds H.264 Access Units directly into `MediaCodec` configured for low-latency (`KEY_LOW_LATENCY`), rendering zero-copy onto `SurfaceView` with stale-frame dropping.
- **Audio Thread (`AudioTrack` Low-Latency Mode):** Decodes Opus packets and writes PCM frames to `AudioTrack` (`PERFORMANCE_MODE_LOW_LATENCY`).

---

## 4. Latency Budget

### Input-to-Action (WiFi Target: `< 40 ms`)
| Stage | Budget |
|---|---|
| Android touch/gamepad sample + serialize + encrypt | `2 ms` |
| WiFi UDP transmission (5 GHz local LAN) | `3–5 ms` |
| Mac decrypt + virtual key map + `CGEventPost` | `2 ms` |
| Emulator frame poll + display update | `8–16 ms` |
| **Total Input-to-Action** | **`15–25 ms`** (well under `40 ms`) |

### Input-to-Action (Bluetooth Target: `< 60 ms`)
| Stage | Budget |
|---|---|
| Android input sample + serialize + encrypt | `2 ms` |
| BLE GATT Write Without Response / RFCOMM (15–30 ms conn interval) | `15–30 ms` |
| Mac decrypt + `CGEventPost` | `2 ms` |
| Emulator frame poll | `8–16 ms` |
| **Total Input-to-Action (BT)** | **`27–50 ms`** (under `60 ms`) |

### Video Pipeline (60 fps = `16.67 ms` frame interval)
| Stage | Budget |
|---|---|
| ScreenCaptureKit capture | `2–4 ms` |
| VideoToolbox HW H.264 encode (no B-frames) | `3–5 ms` |
| WiFi UDP packetization + transit | `3–6 ms` |
| Android MediaCodec HW decode to `SurfaceView` | `4–8 ms` |
| **Total Glass-to-Glass** | **`12–23 ms`** (~1–1.5 frames at 60 fps) |

---

## 5. Security Model

1. **Zero Cloud, Local-Only:** No accounts, analytics, or external servers. Discovery and traffic stay strictly on the local network or direct Bluetooth link.
2. **Pairing & Key Exchange:**
   - Mac generates an ephemeral X25519 keypair and displays a 6-digit verification code + QR payload containing host identity, public key fingerprint, and endpoint hints.
   - Phone and Mac perform X25519 ECDH + HKDF-SHA256 using the 6-digit PIN as an authenticated salt/context to derive symmetric session keys.
   - Long-term device public keys are stored in macOS Keychain / Android EncryptedSharedPreferences (Keystore-backed).
3. **Authenticated Encryption:** Every packet on CONTROL, INPUT, VIDEO, and AUDIO is encrypted with **ChaCha20-Poly1305** (or AES-256-GCM) with a per-packet nonce derived from channel ID + monotonic 64-bit sequence number.
4. **Replay & Tamper Protection:** Monotonic sequence-number sliding window rejects replayed or out-of-window packets.
5. **Auth-Gated Input Injection:** `CGEvent` injection is hard-disabled unless an authenticated session is active. Mac shows a persistent menu-bar indicator and provides an emergency Disconnect hotkey (`Cmd+Opt+Esc` / configurable).
