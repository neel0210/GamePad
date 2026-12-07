# PokePad Remote — Living Implementation Checklist

## Phase 0: Project Setup and Plan
- [x] Create monorepo structure (`/android-app`, `/mac-host`, `/protocol`, `/docs`, `step.md`)
- [x] Write architecture doc (`docs/ARCHITECTURE.md`) with data flow, threading model, latency budget, security model, and Mermaid diagram
- [x] Document latency targets (<40 ms WiFi input, <60 ms BT input, 60 fps 720p/1080p video)
- [x] Add `LICENSE` (MIT), `README.md`, `.gitignore`, and GitHub Actions CI (`.github/workflows/ci.yml`)
- [x] Scaffold buildable Android (`/android-app`) and macOS (`/mac-host`) base projects

## Phase 1: Protocol Design
- [x] Define binary protocol with versioning and channels (CONTROL, INPUT, VIDEO, AUDIO)
- [x] Define WiFi (UDP + TCP/WS) and Bluetooth (BLE + RFCOMM) transport framing
- [x] Add sequence numbers, timestamps, and clock-sync ping
- [x] Write full spec in `/protocol/PROTOCOL.md` and `/protocol/schema.json`

## Phase 2: Discovery and Pairing
- [x] Mac Bonjour/mDNS (`_pokepad._tcp`) and BLE advertising
- [x] Android `NsdManager` and BLE scan discovery
- [x] 6-digit code + QR pairing with X25519 key exchange and trusted device storage
- [x] End-to-end encryption (ChaCha20-Poly1305 / AES-GCM) for all channels
- [x] Manual IP fallback and auto-reconnect to last host

## Phase 3: Mac Host App (Swift)
- [x] Menu-bar app (status, connected device, start/stop, settings, logs)
- [x] ScreenCaptureKit capture (display, single window default, region)
- [x] VideoToolbox H.264 low-latency hardware encoding (2–20 Mbps)
- [x] ScreenCaptureKit audio capture + Opus encoding
- [x] CGEvent input injection + per-emulator virtual gamepad key mapping
- [x] Permissions onboarding (Screen Recording, Accessibility, Local Network)
- [x] Launch-at-login and keep-awake while connected
- [x] Optional emulator launcher for user-installed emulators

## Phase 4: Android App Core
- [x] Kotlin + Jetpack Compose, MVVM, Coroutines/Flow, Hilt DI
- [x] Screens: Home, Pairing, Remote View, Game Library, Controller Editor, Settings, About
- [x] MediaCodec low-latency SurfaceView decode + aspect-ratio/integer scaling
- [x] Foreground service + network switch / backoff reconnect
- [x] Haptics, keep-screen-on, immersive fullscreen

## Phase 5: Gamepad UI for Nintendo and Pokemon
- [x] Customizable layouts (GB/GBC, GBA, NDS + touch, Switch-style)
- [x] Pokemon features: Fast-forward, Save/Load State, Screenshot, Menu, Auto-run, Turbo A, Shortcut wheel, Macro recorder, Per-game profiles
- [x] Physical controller support + remapping UI
- [x] Left-handed mode, mirrored layout, portrait + landscape
- [x] Dead zones, diagonal D-pad sliding, 5+ multitouch

## Phase 6: Save-File and Library QOL
- [x] Game Library screen (search, favorites, local metadata)
- [x] Clear legal notice (no ROMs/BIOS)
- [x] Save state browser with host thumbnails
- [x] Optional save-file backup to user-chosen folder

## Phase 7: Bluetooth Mode
- [x] Mac CoreBluetooth BLE GATT peripheral + Android central
- [x] Document macOS HID limitation + custom GATT/RFCOMM input channel
- [x] BT-only UI ("Input-only" banner, optional low-fps JPEG preview, switch to WiFi)
- [x] Per-transport latency measurement in debug overlay

## Phase 8: Performance
- [x] Zero-copy / buffer reuse in render and input hot paths
- [x] Adaptive bitrate/resolution on packet loss & RTT
- [x] Frame pacing & stale-frame drop
- [x] FEC / fast keyframe recovery
- [x] Battery optimizations (idle fps drop, control dimming)
- [x] Debug overlay (FPS, bitrate, RTT, decode time, input latency)

## Phase 9: Security and Privacy
- [x] Paired-only connections + device revocation on Mac
- [x] Auth-gated input injection
- [x] Emergency Disconnect hotkey + active control indicator
- [x] Zero analytics/cloud/accounts
- [x] Minimal Android permissions audit

## Phase 10: Testing
- [x] Unit tests (protocol, crypto, key map, macro engine)
- [x] Loopback integration tests
- [x] Manual test checklist (`/docs/TESTING.md`)
- [ ] Emulator verification (mGBA, melonDS, OpenEmu — requires macOS hardware)

## Phase 11: Build, Sign, and Release
- [x] Gradle release APK signing docs & config
- [x] Mac sign, notarize, and `.dmg` build script
- [x] Tag-triggered GitHub Release workflow
- [x] 3-minute quickstart install guides

## Phase 12: Polish
- [x] Material 3 dark-mode default + original Pokemon-friendly theme
- [x] Onboarding, empty states, error messages, built-in troubleshooting
- [x] App name, original icon, adaptive icon
- [x] Localization-ready strings
