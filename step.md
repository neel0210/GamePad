# GamePad Remote — Implementation Checklist

## Phase 0: Project Setup and Plan
- [x] Monorepo structure (`/android-app`, `/mac-host`, `/host-rs`, `/docs`, `PROTOCOL.md`, `step.md`)
- [x] `LICENSE` (MIT), `README.md`, `.gitignore`, GitHub Actions CI & Dependabot

## Phase 1: Protocol v2 Design (`0x02`)
- [x] Binary v2 packet header (`MAGIC = 0x504B`, `VERSION = 0x02`, channels `CONTROL` and `INPUT`)
- [x] Single monotonic TX sequence counter per direction + 128-packet sliding replay window (`seq >= 1`)
- [x] Clock-sync ping/pong over encrypted UDP (`CLOCK_SYNC_PING` / `CLOCK_SYNC_PONG`)
- [x] Full wire specification in `PROTOCOL.md`

## Phase 2: Discovery, SPAKE2-P256 Pairing & Re-Auth
- [x] Bonjour/mDNS (`_gamepad._tcp`) discovery + manual IP fallback
- [x] RFC 9382 `SPAKE2` (`P256-SHA256-HKDF-HMAC`) over TCP for 6-digit PIN (`authMode=0x00`) and 128-bit QR secret (`authMode=0x01`)
- [x] Global 5-attempt rate limit, 300s TTL, pairing-window gating
- [x] `SESSION_HELLO` / `SESSION_CHALLENGE` / `SESSION_FINISH` HMAC mutual re-auth deriving per-connection `k_c2h` & `k_h2c`
- [x] End-to-end `ChaCha20-Poly1305` AEAD with 24-byte header AAD and sender IP enforcement (fail-closed)

## Phase 3: Desktop Hosts (`mac-host` & `host-rs`)
- [x] Native Swift macOS host (`mac-host` + MIT `CBearSSL` P-256) and cross-platform Rust host (`host-rs` for Windows & macOS)
- [x] `CGEvent` / `SendInput` input injection + keymap profiles
- [x] Input-only architecture (zero Screen Recording, audio, or BLE capture permissions)
- [x] OS Keychain (`SecItem`) & Windows DPAPI (`CryptProtectData`) secret storage
- [x] Opt-in clipboard sync (default off, 4 KB cap)
- [x] Emergency Stop hotkey (global & local) and device revocation clearing active session keys immediately

## Phase 4: Android Client (`android-app`)
- [x] Kotlin + Jetpack Compose, MVVM, Coroutines/Flow, Hilt DI
- [x] Android Keystore AES-256-GCM trusted host storage (fail-closed, zero plaintext fallback)
- [x] CameraX + ZXing QR v2 scanner (`CAMERA` requested only on scan; manual PIN fallback)
- [x] Zero-allocation hot-path gamepad serializer sharing connection sequence counter
- [x] Foreground service session lifecycle, Pokémon themes (Indigo, Rayquaza), layout presets, physical controller pass-through

## Phase 5: Security & Release Engineering
- [x] Ed25519 `.sig` verification (`RELEASE_PUBKEY`) + anti-downgrade version checks across Android, macOS, and Windows updaters
- [x] SHA-pinned GitHub Actions, read-only default permissions, release-only APK signing, `cargo audit`, and Dependabot
