# Install Guide

## Prebuilt Releases (Recommended)

Download Ed25519-signed artifacts from [GitHub Releases](https://github.com/neel0210/GamePad/releases):

| Platform | Artifact | Signature | Requirements |
| --- | --- | --- | --- |
| **macOS (Swift)** | `GamePadHost.dmg` / `GamePadHost-macOS.zip` | `.sig` (Ed25519) | macOS 13+ (Universal `arm64` + `x86_64`) |
| **macOS (Rust)** | `GamePadHost-RS.dmg` / `GamePadHost-RS-macOS.zip` | `.sig` (Ed25519) | macOS 13+ (Universal `arm64` + `x86_64`) |
| **Windows (Rust)** | `gamepad-host.exe` | `.sig` (Ed25519) | Windows 10/11 (x64, optional ViGEmBus for Xbox 360 pads) |
| **Android** | `app-release.apk` | `.sig` (Ed25519) | Android 8.0+ (API 26+) |
| **iOS / iPadOS** | `GamePad-iOS.ipa` | `.sig` (Ed25519) | iOS / iPadOS 16+ (sideload via AltStore / Sideloadly or Xcode) |

> **Free vs. Pro**: Every release ships as a single unified app per platform. Free mode includes full P1 single-player over Wi-Fi & USB, P1 Windows ViGEm Xbox 360 pad, custom layouts, gyro aiming, macros, physical controller passthrough, and 4 core skins. Activating a `GPP1-` license key unlocks P1–P4 local multiplayer and 10 Accent Edition skins across all devices.

### One-Line Verified Installer (macOS, Windows Git Bash & Android ADB)

Downloads the latest release for your OS, verifies its detached Ed25519 `.sig` signature (plus Apple `codesign --verify` on macOS), installs in-place while preserving paired devices and encrypted Pro activation, and launches:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
```

- **Rust macOS host (`GamePadHost-RS.app`)**:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
  ```
- **Also install verified `app-release.apk` onto connected Android phone(s)/tablet(s) via ADB**:
  ```bash
  curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --android
  ```

---

## Build & Install from Source

### Apple (macOS `GamePadHost.app` + iPhone/iPad `GamePad.app`)
```bash
# Run unit tests, generate Xcode project & verify Simulator build
./ios.sh

# Seamlessly build & install onto this Mac + all connected iPhones & iPads
./ios.sh --install

# Or build universal macOS DMG + auto-updater ZIP
./ios.sh --mac-dmg
```

### Rust Host (Windows & macOS)
```bash
cd host-rs
cargo clippy --all-targets -- -D warnings
cargo test --locked
cargo build --locked --release
```

### Android Client
```bash
cd android-app
./gradlew testDebugUnitTest assembleRelease
```
