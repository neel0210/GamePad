# PokePad Remote — Setup Guide

> **Note:** Setup instructions expand as each phase is implemented. Below is the Phase 0 baseline for building both projects from source.

## Prerequisites

- **macOS Host:** macOS 13.0 (Ventura) or later, Xcode 15+ / Swift 5.9+ (Apple Silicon or Intel).
- **Android Client:** Android Studio (or JDK 17/21 + Android SDK 35), Android device running Android 8.0 (API 26) or later.

## Building from Source (Phase 0 Baseline)

### Android App
```bash
cd android-app
./gradlew assembleDebug
```
Output APK: `android-app/app/build/outputs/apk/debug/app-debug.apk`

### macOS Host
```bash
cd mac-host
swift build
```
To run unit tests:
```bash
cd mac-host
swift test
```

## Legal & Content Policy
PokePad Remote does not ship with any emulators, ROMs, BIOS files, or Nintendo/Pokemon assets. Install your own emulators (e.g., mGBA, melonDS, OpenEmu) and supply your own legally obtained game backups.
