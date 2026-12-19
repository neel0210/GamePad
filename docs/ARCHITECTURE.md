# Architecture Overview

GamePad Remote is an **input-only** low-latency Wi-Fi controller and keyboard/mouse forwarder linking an Android client (`com.gamepad.remote`) or iOS client (`com.gamepad.remote.ios`, iPhone & iPad, `ios-app/`) to a macOS (`GamePadHost` Swift or `GamePadHost-RS` Rust) or Windows (`gamepad-host.exe`) desktop host. It performs **no** screen recording, video encoding, audio capture, or Bluetooth transport.

## Components

```text
Android Client (Kotlin / Jetpack Compose) / iOS Client (SwiftUI)
 ├── HostDiscoveryManager (Bonjour/mDNS _gamepad._tcp + subnet probe)
 ├── QrScannerScreen (CameraX + ZXing; permission requested only on scan)
 ├── CryptoEngine (BouncyCastle SPAKE2-P256, HKDF-SHA256, ChaCha20-Poly1305, Ed25519 verify)
 ├── TrustedHostStore (Android Keystore AES-256-GCM / iOS Keychain; fail-closed)
 └── RemoteSessionClient (TCP handshake + single-counter UDP TX/RX + 128-pkt ReplayGuard)
        │
        │  TCP (port 47890): SPAKE2-P256 Pairing / SESSION_HELLO Mutual Re-Auth
        │  UDP (port 47890): Encrypted-Only ChaCha20-Poly1305 Input & Clock Sync
        ▼
Desktop Host (macOS SwiftUI + CBearSSL | macOS/Windows Rust + pakery-spake2)
 ├── TCP Pairing & Re-Auth Server (5s socket timeout, <= 4 concurrent sockets)
 ├── Pairing closed by default, opened only from host UI (5 failed verifications -> pairing closes + secret rotation, escalating lockout, 300s TTL)
 ├── Encrypted UDP Receiver (peer IP check + AEAD verify + 128-pkt ReplayWindow)
 ├── Secure Trust Store (macOS SecItem Keychain | Windows DPAPI CryptProtectData)
 └── OS Input Injector (macOS CGEvent Accessibility | Windows SendInput)
```

## Security Properties

- **Protocol v2 (`0x02`) Only**: Protocol v1 (`0x01`) and unencrypted UDP datagrams are unconditionally rejected.
- **SPAKE2-P256 PAKE**: Pairing uses RFC 9382 `SPAKE2` (`P256-SHA256-HKDF-HMAC`). QR codes carry an independent 128-bit random secret (`authMode = 0x01`), separate from the 6-digit manual PIN (`authMode = 0x00`).
- **Mutual Re-Authentication**: Booting or reconnecting never restores live UDP session keys directly. Clients authenticate via `SESSION_HELLO` -> `SESSION_CHALLENGE` -> `SESSION_FINISH` HMAC using their stored `root_psk` to derive fresh directional keys (`k_c2h`, `k_h2c`).
- **Replay & Nonce Safety**: One monotonic `u64` sequence counter (`>= 1`) per direction protects all channels (`INPUT` + `CONTROL`) under `[dir(1), 0(3), seq(8)]`. Receivers enforce a 128-packet sliding replay window reset only on new connection keys.
- **Revocation & Emergency Stop**: Revoking a paired device (`device_id`) or triggering the emergency stop clears active session keys and stops input injection immediately.
- **Verified Updaters**: Android, macOS, and Windows self-updaters check detached Ed25519 signatures (`.sig`) against the embedded `RELEASE_PUBKEY` and reject version downgrades.

See [PROTOCOL.md](../protocol/PROTOCOL.md) for the exact wire specification.
