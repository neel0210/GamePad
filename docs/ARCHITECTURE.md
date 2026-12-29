# Architecture Overview

GamePad Remote is an **input-only** low-latency Wi-Fi and USB controller, virtual Xbox 360 pad, and keyboard/mouse forwarder linking **Android**, **iPhone**, and **iPad** clients to a **macOS** (`GamePadHost` Swift or `GamePadHost-RS` Rust) or **Windows** (`gamepad-host.exe` Rust) desktop host. It performs **no** screen recording, video encoding, audio capture, or Bluetooth transport.

## Components

```text
Mobile Clients (Android Kotlin/Compose | iOS & iPadOS SwiftUI + GamePadCore)
 ├── Discovery (Bonjour/mDNS _gamepad._tcp, subnet probe, USB ADB reverse / RNDIS tether)
 ├── Pairing & Auth (QR v2 camera scan + 6-digit PIN; SPAKE2-P256 + SESSION_HELLO HMAC)
 ├── Transport (Encrypted ChaCha20-Poly1305 over UDP or TCP USB tunnel + 128-pkt ReplayWindow)
 ├── Secure Trust & License Vault (Android Keystore AES-256-GCM | iOS Keychain)
 └── Input Engine (Multi-touch console layouts, CoreMotion/Sensor gyro, GCController/InputDevice passthrough)
        │
        │  TCP (port 47890): SPAKE2-P256 Pairing / SESSION_HELLO Re-Auth / Encrypted USB Tunnel
        │  UDP (port 47890): Encrypted-Only ChaCha20-Poly1305 Input, Clock Sync & Signed Entitlement
        ▼
Desktop Hosts (macOS SwiftUI + CBearSSL | Windows & macOS Rust + pakery-spake2)
 ├── TCP Pairing, Separate Re-Auth Limiter & Pinned USB Tunnel Server (port 47890)
 ├── Encrypted Multi-Controller Session Router (P1 Free; P1–P4 with verified Pro lease)
 ├── Secure Storage (macOS Keychain + IOPlatformUUID ChaChaPoly | Windows DPAPI CryptProtectData)
 └── OS Input Injector (Windows ViGEmBus XInput P1–P4 + SendInput | macOS CGEvent Accessibility)
```

## Security & Entitlement Properties

- **Protocol v2 (`0x02`) Only**: Protocol v1 (`0x01`) and unencrypted data frames are unconditionally rejected.
- **SPAKE2-P256 PAKE**: Pairing uses RFC 9382 `SPAKE2` (`P256-SHA256-HKDF-HMAC`). QR codes carry an independent 128-bit random secret (`authMode = 0x01`), separate from the 6-digit manual PIN (`authMode = 0x00`).
- **Mutual Re-Authentication**: Reconnecting authenticates via `SESSION_HELLO` -> `SESSION_CHALLENGE` -> `SESSION_FINISH` HMAC using `root_psk` to derive fresh directional keys (`k_c2h`, `k_h2c`), isolated from pairing rate-limit lockouts.
- **Replay & Nonce Safety**: One monotonic `u64` sequence counter (`>= 1`) per direction protects all channels (`INPUT` + `CONTROL`) under `[dir(1), 0(3), seq(8)]` with a 128-packet sliding replay window.
- **Pinned Server-Verified Pro Leases**: Pro features (P2–P4 slots and 10 Accent Edition skins) require a `GPP1-` key backed by an active Ed25519-signed `LEASE1` token from the build-pinned HTTPS license server, guarded against clock rollback via monotonic uptime + persisted high-water timestamps and sealed in OS-encrypted vaults.
- **Verified Updaters**: Android, iOS/macOS, and Windows updaters verify detached Ed25519 signatures (`.sig`) against `RELEASE_PUBKEY` and reject version downgrades.

See [PROTOCOL.md](../protocol/PROTOCOL.md) for the exact wire specification.
