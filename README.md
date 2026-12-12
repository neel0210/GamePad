# PokePad Remote

Low-latency screen streaming and Nintendo/Pokemon-focused gamepad remote control from an Android phone to a Windows or macOS host over WiFi and Bluetooth.

> **Legal Notice:** PokePad Remote is a remote-control and local screen-streaming tool only. It does **not** include, bundle, download, or link to any emulators, ROMs, BIOS files, or copyrighted Nintendo/Pokemon assets. Users must supply their own legally obtained software and game files.

## Targets & Architecture

- **Latency Targets:**
  - Input-to-action: `< 40 ms` over WiFi, `< 60 ms` over Bluetooth
  - Video: `60 fps`, `720p` default (`1080p` optional)
- **Platforms:**
  - `/android-app`: Kotlin, Jetpack Compose, Min SDK 26, Target SDK 35
  - `/host-rs`: Cross-platform Rust host (`eframe`/`egui`) for Windows (`.exe`) and macOS (`.app`/`.dmg`) with Pokéball-in-Pokéball QR pairing & live input telemetry
  - `/mac-host`: Native SwiftUI window + menu-bar app, macOS 13+ (Apple Silicon + Intel Universal) with Pokéball QR pairing & ScreenCaptureKit streaming
  - `/protocol`: Binary protocol specification (`PROTOCOL.md`) and JSON schema (`schema.json`)
  - `/docs`: Architecture, setup, and troubleshooting guides

## macOS Quick Install (One-Liner)

Install/update `PokePadHost.app` and clear macOS Gatekeeper quarantine automatically:

```bash
curl -fsSL https://raw.githubusercontent.com/neel0210/PokePad/main/install.sh | bash
```

## Build & Release Studio

Run the Python dark-mode GUI (or CLI/TUI) via `build.py` or `./build.sh`:

```bash
python build.py             # Launch dark-mode Build & Release Studio GUI (with live ADB logcat)
python build.py --cli       # Terminal menu
./build.sh --exe            # Build Windows .exe (or --android / --dmg / --all)
python build.py --adb-test  # Build, install APK, and capture ADB logcat
python build.py --git-release v0.1.0  # Tag, push, and create GitHub Release with artifacts
```

## Mobile App Screenshots

| Home | Pokéball QR Scanner | Settings & Controls |
| :---: | :---: | :---: |
| <img src="docs/screenshots/mobile-home.png" width="240" alt="PokePad Remote Home" /> | <img src="docs/screenshots/mobile-qr-scanner.png" width="240" alt="Pokéball QR Scanner" /> | <img src="docs/screenshots/mobile-settings.png" width="240" alt="Settings & Controls" /> |

## Repository Structure

```text
/android-app   # Android client (Kotlin + Jetpack Compose)
/host-rs       # Cross-platform Rust desktop host (Windows .exe + macOS .app/.dmg)
/mac-host      # macOS native companion app (Swift + SwiftUI)
/protocol      # Shared binary protocol spec + JSON schema
/docs          # Architecture, setup, and troubleshooting docs
build.py       # Dark-mode GUI / CLI build, live logcat & Git release studio
build.sh       # Shell wrapper forwarding to build.py
step.md        # Living phase-by-phase progress checklist
```

## Documentation

- [Architecture](docs/ARCHITECTURE.md)
- [Setup Guide](docs/SETUP.md)
- [Troubleshooting](docs/TROUBLESHOOTING.md)
- [Protocol Specification](protocol/PROTOCOL.md)
- [Build & Phase Checklist](step.md)

## License

MIT — see [LICENSE](LICENSE).
