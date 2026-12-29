# Testing Guide

## Automated Test Suites

### Rust Host (`host-rs` — Windows & macOS)
```bash
cd host-rs
cargo clippy --all-targets -- -D warnings
cargo test --locked
```
Covers Protocol v2 header/replay window enforcement, SPAKE2-P256 pairing & wrong-PIN rejection, directional key/nonce uniqueness, isolated pairing vs. re-auth rate limiting, QR v2 URI generation, DPAPI/Keychain encrypted config & license vault persistence, runtime XOR-sharded Ed25519 key/lease verification, monotonic clock rollback protection, keymap mappings (`protocol/keymaps.json`), and Ed25519 updater signature/anti-downgrade verification.

### Apple Client & macOS Swift Host (`ios_app`)
```bash
cd ios_app
swift test
```
Covers `GamePadCoreTests` (iOS/iPadOS protocol v2, SPAKE2-P256, replay window, ergonomic phone/tablet layouts, Accent Edition contrast, XOR-sharded `GPP1`/`LEASE1` verification, encrypted persistence, and release selection) and `GamePadHostTests` (macOS license/lease verification, encrypted `GPENC2` disk vault, fail-closed server-lease policy, ADB state parser, and player slot gates).

### Android Client (`android-app`)
```bash
cd android-app
./gradlew testDebugUnitTest assembleRelease
```
Covers RFC 9382 Appendix B P-256 vectors (`BouncyCastle`), XOR-sharded `GPP1`/`LEASE1` verification & flag/revocation enforcement (`LicenseVerifierTest`), Ed25519 updater & `"dev"` SHA handling (`AppUpdaterTest`), v2 `ProtocolTest` (`v1` rejection), v2 QR `secret=` parser (`QrPairingParserTest`), 128-packet `ReplayGuard`, loopback UDP v2 session (`LoopbackSessionIntegrationTest`), layout/preset engines, gyro math, and R8 release minification (`assembleRelease`).

## Manual Verification Checklist

- [ ] Pair iPhone/iPad and Android with macOS Swift host and Windows/macOS Rust host via both QR v2 (`secret=`) and 6-digit PIN.
- [ ] Verify Free tier allows P1 Wi-Fi/USB gameplay and Windows ViGEm Xbox 360 toggle while gating P2–P4 slots and 10 Accent Edition skins behind an active Pro lease.
- [ ] Reconnect a trusted device >6 times consecutively and confirm pairing PIN/QR is not locked out.
- [ ] Connect Android via USB (`adb reverse` or USB tethering) and verify low-latency input + clean key release on cable unplug.
- [ ] Revoke paired device or deactivate Pro license while connected and confirm immediate host session/entitlement drop.
