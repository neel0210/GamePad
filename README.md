<p align="center">
  <img src="docs/assets/logo.png" width="96" alt="GamePad Remote Logo" />
</p>

<h1 align="center">GamePad Remote</h1>

<p align="center">
  Free and open-source Wi-Fi gamepad and keyboard remote controller from Android and iOS (iPhone &amp; iPad) to Windows &amp; macOS.<br/>
  Encrypted end-to-end with Protocol v2 (<code>SPAKE2-P256</code> PAKE pairing + directional <code>ChaCha20-Poly1305</code> AEAD).
</p>

- **100% Free & Open Source** ([MIT License](LICENSE)) — GamePad is free and open source under the MIT License. New features are developed in the paid GamePad Pro edition.
- **Maintenance Mode** — this free edition receives security updates only; all new features land in GamePad Pro (see [PRO.md](PRO.md)). No ads, no telemetry, and zero accounts or analytics
- **Local Wi-Fi Input-Only** — pairs via v2 128-bit QR code (`gamepad://pair?v=2&...&secret=...`) or 6-digit PIN over local Wi-Fi UDP (`< 40 ms` target latency)
- **Zero Recording / Screen Permissions** — forwards controller & keyboard/mouse input only; does **not** capture or stream screen video, audio, or BLE

---

## Supported Emulators & Platforms

Pre-configured keymaps (all buttons & sticks click-to-remap on macOS and Windows):

| Category | Profiles |
| --- | --- |
| **Switch** | Ryujinx, Eden / Citron / Sudachi, NX Play |
| **Nintendo Handheld** | Azahar / Citra (3DS), melonDS (DS), mGBA (GB / GBC / GBA) |
| **GameCube / Wii** | Dolphin |
| **PlayStation** | PCSX2 (PS2), DuckStation (PS1), PPSSPP (PSP), RPCS3 (PS3) |
| **Multi-System** | RetroArch, OpenEmu |
| **PC Games** | PC Games (WASD + custom bindings) |

Android & iOS layouts: **Switch**, **PlayStation**, **PC / Xbox**, **DS / 3DS**, **GBA**, **GB / GBC**.

- **Auto-Switch by Active App**: macOS & Windows hosts detect the focused emulator and switch keymaps automatically (per-profile custom bindings + JSON import/export on macOS).
- **Signed Release Manifest**: Every release publishes Ed25519-signed `manifest.json` + `.sig` checksums.

---

## Screenshots

| macOS / Desktop Host | Android Client (Dark Mode) |
| :---: | :---: |
| <img src="docs/assets/host-macos.png" width="520" alt="GamePad Host on macOS" /> | <img src="docs/assets/android-home.png" width="230" alt="GamePad Remote Android Home" /> |

---

## Install & Updates

### macOS One-Liner Installer

Installs `GamePadHost.app` into `/Applications` (or `~/Applications`), verifies both the Ed25519 release signature (`.sig`) and the Developer ID code signature, and launches the app:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
```

To install the cross-platform Rust host (`GamePadHost-RS.app`) instead of the native Swift host:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
```

### Windows & Android

Download signed release artifacts from [GitHub Releases](https://github.com/neel0210/GamePad/releases):

| Platform | Artifact | Signature / Notes |
| --- | --- | --- |
| **macOS (Swift)** | `GamePadHost.dmg` / `GamePadHost-macOS.zip` | + `.sig` Ed25519 signature, Universal (`arm64` + `x86_64`), macOS 13+ |
| **macOS (Rust)** | `GamePadHost-RS-macOS.zip` | + `.sig` Ed25519 signature, Universal (`eframe`/`egui`), macOS 13+ |
| **Windows (Rust)** | `gamepad-host.exe` | + `.sig` Ed25519 signature, Standalone x64 executable |
| **Android** | `app-release.apk` | + `.sig` Ed25519 signature, Release-signed APK (Min SDK 26 / Target SDK 36) |
| **iOS** | Build from source (`ios-app/`) | Xcode project for iPhone & iPad (iOS 16+); no App Store/TestFlight build yet, no CI coverage — see [ios-app/README.md](ios-app/README.md) |

### In-App Auto-Updater (Ed25519 Verified)

Every desktop host (`mac-host`, `host-rs`) and the Android app checks GitHub Releases, blocks version downgrades, and verifies the detached `.sig` Ed25519 signature against the embedded `RELEASE_PUBKEY` before launching the installer or replacing binaries:
- **macOS (`GamePadHost`)**: Downloads & Ed25519-verifies `.zip`/`.dmg`, stages replacement without stripping Gatekeeper quarantine, and relaunches.
- **Windows / macOS (`host-rs`)**: Downloads & Ed25519-verifies `.exe`/`.zip`, atomically swaps binary, and relaunches.
- **Android**: Downloads & Ed25519-verifies `app-release.apk` before invoking the system package installer via `FileProvider`.

---

## Security Architecture (Protocol v2)

- **PAKE Pairing (RFC 9382 `SPAKE2` P-256 + SHA-256 + HKDF + HMAC)**: Never exposes keys without secret knowledge; QR codes carry an independent 128-bit random secret (`authMode = 0x01`), separate from the 6-digit manual PIN (`authMode = 0x00`).
- **Brute-Force Protection**: Pairing is closed by default and opens only from an explicit host UI action; secrets expire after 300 seconds, and 5 failed verifications in one opening close pairing until it is reopened from the host UI. Hosts accept only private/link-local LAN sources — loopback included in the rejection, with no exceptions to the pairing window, expiry, or rate limits.
- **Re-Authentication & Fail-Closed Session Keys**: Reconnecting clients authenticate via `SESSION_HELLO` → `SESSION_CHALLENGE` → `SESSION_FINISH` HMAC mutual auth using the stored `root_psk` to derive fresh per-connection directional AEAD keys (`k_c2h`, `k_h2c`). No session keys or input injection activate on app boot.
- **Secure Storage**: macOS Keychain (`SecItem`), Windows DPAPI (`CryptProtectData`), and Android Keystore AES-256-GCM, and iOS Keychain (no plaintext fallback).
- **Minimal Permissions**: Android and iOS request camera access only when scanning QR (with manual PIN fallback on denial); macOS host requires only Accessibility input permission.

---

## Build & CI

- **`.github/workflows/ci.yml`** — Runs `cargo audit`, unit tests, and signed release builds across Android APK, macOS Swift `.app`/`.dmg`, macOS Rust `.app`, and Windows `.exe`.
- **`.github/workflows/release.yml`** — Builds & Ed25519-signs tagged `v*` releases.

See [Install Guide](docs/INSTALL.md) for local build commands.

---

## Repository Structure

```text
/android-app   # Android client (Kotlin + Jetpack Compose + BouncyCastle SPAKE2-P256)
/ios-app       # iOS client for iPhone & iPad (SwiftUI + CryptoKit + vendored CBearSSL SPAKE2-P256)
/host-rs       # Cross-platform Rust desktop host (Windows .exe + macOS .app)
/mac-host      # Native macOS host (Swift + SwiftUI + CBearSSL P-256)
/protocol      # Protocol v2 specification (PROTOCOL.md) + shared keymap presets (keymaps.json)
/docs          # Architecture, install, setup, testing, and troubleshooting docs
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

---

## Disclaimer

- **Free & Open-Source Software:** GamePad Remote (this repository) is free and open source under the MIT License and is in maintenance mode: only security updates will be released here. All new features are developed in the paid GamePad Pro edition, whose source code is private. GamePad Pro is a separate product with its own license. See [PRO.md](PRO.md).
- **No Affiliation:** GamePad Remote is **not** affiliated with, endorsed by, sponsored by, or connected in any way to any console manufacturer or emulator author.
- **No ROMs, Keys, BIOS, or Game Assets:** This repository contains input-forwarding and local pairing software only.
- **As-Is Software:** This software is provided "AS IS", without warranty of any kind, express or implied. Use at your own responsibility.

## License

Released under the [MIT License](LICENSE). Third-party BearSSL P-256 code in [mac-host/Sources/CBearSSL](mac-host/Sources/CBearSSL/LICENSE) is also MIT-licensed.
