# PokePad Remote

Open-source, non-profit Wi-Fi gamepad and keyboard remote controller from an Android phone to a Windows or macOS desktop host, encrypted end-to-end with X25519 key exchange and ChaCha20-Poly1305.

- **100% Free & Open Source** ([MIT License](LICENSE))
- **Strictly Non-Profit** — no ads, no subscriptions, no paywalls, no telemetry, and zero accounts or analytics
- **Local Network Only** — pairs via Pokéball QR code or 6-digit PIN over local Wi-Fi UDP (`< 40 ms` target latency)

---

## Install & Updates

### macOS One-Liner (Bypasses Gatekeeper)

Installs `PokePadHost.app` into `/Applications` (or `~/Applications`), clears macOS Gatekeeper quarantine (`xattr -cr`), and launches the app:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/PokePad/main/install.sh | bash
```

To install the cross-platform Rust host (`PokePadHost-RS.app`) instead of the native Swift host:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/PokePad/main/install.sh | bash -s -- --rs
```

### Windows & Android

Download binaries from [GitHub Releases](https://github.com/neel0210/PokePad/releases):

| Platform | Artifact | Notes |
| --- | --- | --- |
| **macOS (Swift)** | `PokePadHost.dmg` / `PokePadHost-macOS.zip` | Universal (`arm64` + `x86_64`), macOS 13+ |
| **macOS (Rust)** | `PokePadHost-RS-macOS.zip` | Universal (`eframe`/`egui`), macOS 13+ |
| **Windows (Rust)** | `pokepad-host.exe` | Standalone x64 executable |
| **Android** | `app-debug.apk` (or signed release APK) | Min SDK 26 / Target SDK 36 (Kotlin + Jetpack Compose) |

### In-App Auto-Updater

Every desktop host (`mac-host`, `host-rs`) and the Android app automatically checks GitHub Releases on launch and shows an **Install update** prompt when a newer build is published:
- **macOS (`PokePadHost`)**: Downloads `.zip`/`.dmg`, stages replacement in-place (or `~/Downloads`), and relaunches.
- **Windows / macOS (`host-rs`)**: Atomically swaps `pokepad-host.exe` (via `.old` rename) or extracts `.app` and relaunches.
- **Android**: Downloads the `.apk` with progress tracking and opens the system package installer via `FileProvider`.

---

## Platforms & Architecture

- **`/android-app`** — Kotlin, Jetpack Compose, Hilt, Min SDK 26, Target SDK 36; Pokéball QR scanner (`CameraX` + `ZXing`), customizable console layouts, physical controller pass-through, and in-app APK updater.
- **`/host-rs`** — Rust (`eframe`/`egui`) host for Windows and macOS (`macOS` accessibility check, Windows input injection, clipboard sync, responsive two-column UI, and self-updater).
- **`/mac-host`** — Native Swift/SwiftUI macOS host (`CGEvent` input injection, keymap profiles, menu-bar status monitor, and self-updater).
- **`/protocol`** — Binary packet format specification ([PROTOCOL.md](protocol/PROTOCOL.md)) and JSON schema ([schema.json](protocol/schema.json)).
- **`/docs`** — Architecture, install, setup, and troubleshooting guides.

---

## Mobile App Screenshots

| Home | Pokéball QR Scanner | Settings & Controls |
| :---: | :---: | :---: |
| <img src="docs/screenshots/mobile-home.png" width="240" alt="PokePad Remote Home" /> | <img src="docs/screenshots/mobile-qr-scanner.png" width="240" alt="Pokéball QR Scanner" /> | <img src="docs/screenshots/mobile-settings.png" width="240" alt="Settings & Controls" /> |

---

## Developer Build & CI

CI workflows in [.github/workflows](.github/workflows):
- **`ci.yml`** — Builds Android APK, macOS Swift `.app`/`.dmg`, macOS Rust `.app`, and Windows `.exe` on every push, publishing the rolling `latest` release from `main`.
- **`release.yml`** — Builds signed/tagged release artifacts on `v*` tags or manual `workflow_dispatch`.

Local build studio (`build.py` / `build.sh`):

```bash
python build.py             # Launch Build & Release Studio GUI (with live ADB logcat)
python build.py --cli       # Terminal menu
./build.sh --exe            # Build Windows .exe (or --android / --dmg / --all)
python build.py --adb-test  # Build, install APK, and capture ADB logcat
```

---

## Repository Structure

```text
/android-app   # Android client (Kotlin + Jetpack Compose)
/host-rs       # Cross-platform Rust desktop host (Windows .exe + macOS .app)
/mac-host      # Native macOS host (Swift + SwiftUI)
/win-host      # Legacy/supporting Windows host tooling
/protocol      # Binary protocol spec + JSON schema
/docs          # Architecture, install, setup, and troubleshooting docs
/website       # Static project site files
install.sh     # macOS one-liner installer (clears Gatekeeper quarantine)
build.py       # Local Build & Release Studio
build.sh       # Shell wrapper forwarding to build.py
step.md        # Phase-by-phase development checklist
```

---

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Install Guide](docs/INSTALL.md)
- [Setup Guide](docs/SETUP.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Protocol Specification](protocol/PROTOCOL.md)
- [Phase Checklist](step.md)

---

## Disclaimer

- **Non-Profit & Open-Source Software:** PokePad Remote is an independent, non-profit hobbyist and open-source project released free of charge under the MIT License. No commercial entity, paid features, advertisements, or monetization exist anywhere in this project.
- **No Affiliation / Trademarks:** PokePad Remote is **not** affiliated with, endorsed by, sponsored by, or connected in any way to Nintendo Co., Ltd., The Pokémon Company, Creatures Inc., Game Freak Inc., or any emulator author. "Nintendo", "Switch", "3DS", "NDS", "Pokémon", and "Pokéball" are trademarks of their respective owners and are referenced solely to describe controller layouts and input compatibility.
- **No ROMs, Keys, BIOS, or Game Assets:** This repository contains input-forwarding and local pairing software only. It does **not** contain, bundle, download, host, or link to copyrighted games, ROMs, BIOS files, decryption keys, firmware, or proprietary assets. Users are solely responsible for supplying legally obtained software and backups in accordance with applicable laws.
- **As-Is Software:** This software is provided "AS IS", without warranty of any kind, express or implied. Use at your own responsibility.

---

## License

Released under the [MIT License](LICENSE).
