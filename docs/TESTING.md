# Testing Guide

## Automated Test Suites

### Rust Host (`host-rs`)
```bash
cd host-rs
cargo check --all-targets
cargo test
```
Covers Protocol v2 header/replay window enforcement, SPAKE2-P256 pairing & wrong-PIN rejection, directional key/nonce uniqueness, global rate limiter, QR v2 URI generation, Keychain/DPAPI config scrubbing, keymap mappings (`protocol/keymaps.json`), and Ed25519 updater signature/anti-downgrade verification.

### macOS Swift Host (`mac-host`)
```bash
cd mac-host
swift test
```
Covers RFC 9382 Appendix B P-256 SPAKE2 test vectors (`CBearSSL`), wrong-PIN confirmation failure, non-repeating directional key/nonce pairs, Ed25519 signature rejection, v2 header / v1 rejection, 128-packet replay window, keymaps, and updater checks.

### Android Client (`android-app`)
```bash
cd android-app
./gradlew testDebugUnitTest
```
Covers RFC 9382 Appendix B P-256 vectors (`BouncyCastle 1.87`), Ed25519 updater verification, v2 `ProtocolTest` (`v1` rejection), v2 QR `secret=` parser (`QrPairingParserTest`), 128-packet `ReplayGuard`, loopback UDP v2 session (`LoopbackSessionIntegrationTest`), layout engine, and macro engine.

## Manual Verification Checklist

- [ ] Pair Android with macOS Swift host and Windows/macOS Rust host via both QR v2 (`secret=`) and 6-digit PIN.
- [ ] Trigger 5 wrong PINs and confirm global 30s lockout + rotated PIN/QR.
- [ ] Kill/relaunch host and verify phone must complete `SESSION_HELLO` re-auth before input resumes.
- [ ] Revoke paired device on host and verify active UDP keys clear and reconnection is denied.
- [ ] Verify latency `< 40 ms` over 5 GHz Wi-Fi and test responsive input in target emulator window.
- [ ] Deny camera permission in Android QR scanner and confirm manual PIN fallback works.
