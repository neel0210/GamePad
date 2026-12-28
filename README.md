<p align="center">
  <img src="docs/assets/logo.png" width="96" alt="GamePad Remote Logo" />
</p>

<h1 align="center">GamePad Remote</h1>

<p align="center">
  Low-latency encrypted Wi-Fi &amp; USB gamepad, keyboard, and mouse controller for <strong>iPhone, iPad, Android, Windows &amp; macOS</strong>.<br/>
  End-to-end encrypted with Protocol v2 (<code>SPAKE2-P256</code> PAKE pairing + directional <code>ChaCha20-Poly1305</code> AEAD).
</p>

GamePad Remote is a single app on every platform. Some capabilities are
unlocked with a license key entered in the app; everything else works
without one. See [PRIVACY.md](PRIVACY.md) and
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Install & Updates

### macOS One-Liner Installer

Installs `GamePadHost.app` into `/Applications` (or `~/Applications`), verifies both the Ed25519 release signature (`.sig`) and Developer ID code signature, and launches the app:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
```

To install the cross-platform Rust host (`GamePadHost-RS.app`) instead of the native Swift host:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
```

### iOS / iPadOS Builder (`./ios.sh`)

```bash
./ios.sh          # Run tests, generate Xcode project, build Simulator
./ios.sh --test   # SwiftPM unit tests only
./ios.sh --device # Release build for physical iPhone/iPad
./ios.sh --ipa    # Unsigned ios_app/dist/GamePad.ipa (AltStore / Sideloadly)
./ios.sh --open   # Generate & open GamePadIOS.xcodeproj in Xcode
./ios.sh --clean  # Remove build artifacts
```

### Windows & Android

Download signed release artifacts from [GitHub Releases](https://github.com/neel0210/GamePad/releases):

| Platform | Artifact | Notes |
| --- | --- | --- |
| **iOS / iPadOS** | `GamePad.ipa` / Xcode build | iOS 16+ universal (iPhone & iPad) |
| **macOS (Swift)** | `GamePadHost.dmg` / `GamePadHost-macOS.zip` | + `.sig` Ed25519 signature, Universal (`arm64` + `x86_64`), macOS 13+ |
| **macOS (Rust)** | `GamePadHost-RS-macOS.zip` | + `.sig` Ed25519 signature, Universal, macOS 13+ |
| **Windows (Rust)** | `gamepad-host.exe` | + `.sig` Ed25519 signature, standalone x64 executable |
| **Android** | `app-release.apk` | + `.sig` Ed25519 signature (SDK 26-36) |

---

## Screenshots

| macOS / Desktop Host | iPhone (iOS 16+) | Android Client (Dark Mode) |
| :---: | :---: | :---: |
| <img src="docs/assets/host-macos.png" width="460" alt="GamePad Host on macOS" /> | <img src="docs/assets/iphone-home.png" width="210" alt="GamePad iPhone Home" /> | <img src="docs/assets/android-home.png" width="210" alt="GamePad Remote Android Home" /> |

---

## Security Architecture (Protocol v2)

- **PAKE Pairing (RFC 9382 `SPAKE2` P-256 + SHA-256 + HKDF + HMAC)**: Never exposes keys without secret knowledge; QR codes carry an independent 128-bit random secret (`authMode = 0x01`), separate from the 6-digit manual PIN (`authMode = 0x00`).
- **Brute-Force Protection**: Pairing is active only while pairing UI/mode is open, expires after 300 seconds, and globally rotates/locks after 5 attempts.
- **Re-Authentication & Fail-Closed Session Keys**: Reconnecting clients authenticate via `SESSION_HELLO` -> `SESSION_CHALLENGE` -> `SESSION_FINISH` HMAC mutual auth using stored `root_psk` to derive fresh per-connection directional AEAD keys (`k_c2h`, `k_h2c`).
- **Secure Storage**: Apple Keychain (`SecItem`), Windows DPAPI (`CryptProtectData`), and Android Keystore AES-256-GCM (no plaintext fallback).
- **Minimal Permissions**: Camera is requested only when scanning QR; macOS host requires only Accessibility input permission.

---

## Repository Structure

```text
/ios_app       # Unified Apple app: iPhone/iPad client + macOS host
/android-app   # Android client (Kotlin + Jetpack Compose)
/host-rs       # Cross-platform Rust desktop host (Windows .exe + macOS .app)
/protocol      # Protocol v2 specification + shared keymap presets
/docs          # Architecture, install, setup, testing, and troubleshooting docs
ios.sh         # Unified Apple builder
install.sh     # Ed25519-verified macOS installer
SECURITY.md    # Coordinated vulnerability disclosure policy
```

---

## Documentation

- [Website](https://gamepad-remote.pages.dev)
- [Architecture](docs/ARCHITECTURE.md)
- [Install Guide](docs/INSTALL.md)
- [Setup Guide](docs/SETUP.md)
- [Testing Guide](docs/TESTING.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Protocol Specification](protocol/PROTOCOL.md)
- [Security Policy](SECURITY.md)
- [Privacy Policy](PRIVACY.md)

---

## License

MIT-licensed; see [LICENSE](LICENSE). Third-party components and their
licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
