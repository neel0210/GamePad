# Install Guide

## Prebuilt Releases (Recommended)

Download signed artifacts from [GitHub Releases](https://github.com/neel0210/GamePad/releases):

| Platform | Artifact | Signature | Requirements |
| --- | --- | --- | --- |
| **macOS (Swift)** | `GamePadHost.dmg` / `GamePadHost-macOS.zip` | `.sig` (Ed25519) | macOS 13+ (Universal `arm64` + `x86_64`) |
| **macOS (Rust)** | `GamePadHost-RS-macOS.zip` | `.sig` (Ed25519) | macOS 13+ (Universal `arm64` + `x86_64`) |
| **Windows (Rust)** | `gamepad-host.exe` | `.sig` (Ed25519) | Windows 10/11 (x64) |
| **Android** | `app-release.apk` | `.sig` (Ed25519) | Android 8.0+ (API 26+) |

### macOS Installer Script

Downloads the latest macOS build, verifies both its Ed25519 `.sig` file and Apple code signature (`codesign --verify`), installs into `/Applications` (or `~/Applications`), and launches:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash
```

Use `--rs` for the Rust macOS build (`GamePadHost-RS.app`):

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/GamePad/main/install.sh | bash -s -- --rs
```

## Build from Source

### macOS Swift Host
```bash
cd ios_app
swift test
./scripts/build_dmg.sh --dmg
```

### Rust Host (Windows & macOS)
```bash
cd host-rs
cargo test
cargo build --release
```

### Android App
```bash
cd android-app
./gradlew testFreeDebugUnitTest testProDebugUnitTest assembleFreeRelease assembleProRelease
```
