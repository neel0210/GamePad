# GamePad Remote for iOS (iPhone & iPad)

Native SwiftUI client that turns an iPhone or iPad into the same encrypted
Wi-Fi gamepad as the Android app. It speaks **Protocol v2** unchanged —
SPAKE2-P256 pairing (QR secret or 6-digit PIN), mutual re-authentication on
reconnect, and ChaCha20-Poly1305 encrypted UDP — so the existing macOS and
Windows hosts need no changes.

- Bundle ID: `com.gamepad.remote.ios` (test target: `com.gamepad.remote.ios.tests`)
- Deployment target: iOS 16.0, iPhone + iPad (`TARGETED_DEVICE_FAMILY = 1,2`)
- Version: 0.03 (build 30), matching the Android client
- No third-party dependencies. P-256 math reuses the vendored CBearSSL
  sources from `mac-host` (copied under `GamePadRemote/Crypto/CBearSSL`,
  MIT — see its `LICENSE`); keep them in sync with `mac-host` if they change.

## Build and run on a device

1. Open `ios-app/GamePadRemote.xcodeproj` in Xcode.
2. Select the **GamePadRemote** target → **Signing & Capabilities** and pick
   your development team. Signing is automatic; no team is committed.
3. Connect your iPhone or iPad, select it as the run destination, and Run.
   - A free Apple ID works for on-device testing (7-day signing).
   - If the bundle ID is taken in your team, change
     `PRODUCT_BUNDLE_IDENTIFIER` for both targets.
4. Run the unit tests with **Product → Test** (`GamePadRemoteTests` covers
   the wire format, replay window, QR parsing, layouts, and the RFC 9382
   SPAKE2 test vector).

There is intentionally **no CI workflow** for the iOS app; it is built and
tested locally in Xcode.

## Pairing

1. Start **GamePad Host** on your Mac or PC and click **New PIN** to open
   pairing (closed by default; codes expire after 300 seconds).
2. Keep the iPhone/iPad and computer on the same Wi-Fi network. Allow
   **Local Network** access when iOS asks — discovery and pairing need it.
3. In the app, **Scan QR code** (camera permission is requested only for
   scanning) or **Enter 6-digit PIN** and pick the discovered host, or enter
   its LAN IP manually. A consent sheet names the host before pairing.
4. Trusted-host records (including the re-authentication key) are stored
   only in the iOS Keychain, this-device-only. Forget a host in Home or
   Settings to revoke it locally.

## Features

Parity with the Android client:

- Bonjour discovery (`_gamepad._tcp`), subnet probe on Rescan, manual IP
- QR + PIN pairing, trusted reconnect, auto-reconnect with backoff
- Layouts: Switch / Dual Stick, PlayStation, PC / Xbox, DS / 3DS, GBA,
  GB / GBC — portrait and landscape placements, responsive scaling from
  iPhone to iPad split view
- Multi-touch buttons, 8-way D-pad, dual analog sticks with dead zone and
  sensitivity, DS touch screen, save/load/fast-forward controls
- Layout editor (drag, scale, opacity), saved presets, left-handed/mirrored
- Macro bar: Dash (L3), Run (B), Turbo A, game-profile shortcuts
  (Bag/Party/Index/Map), macro record + looping playback
- Game profiles (Scarlet/Violet, Legends: Arceus, Legends: Z-A,
  Sword/Shield, BDSP, USUM, Sun/Moon) with layout + shortcut mapping
- Physical Bluetooth/USB controllers via the GameController framework
  (buttons, sticks, analog triggers, D-pad)
- Mouse trackpad (move, left/right click, scroll)
- Opt-in clipboard sync (2 KB effective wire cap), clock-sync latency,
  host version notice, haptics with strength control
- Settings: keep screen on, immersive fullscreen, FPS badge, themes
  (Indigo/Rayquaza), stick dead zone/sensitivity

## Known limits

- **No self-updater.** iOS apps cannot install updates like the Android
  APK; update through Xcode, TestFlight, or the App Store. The app still
  exchanges version info with the host and tells you which side is older.
- **No background session.** iOS suspends the app in the background, so the
  controller session pauses there (Android uses a foreground service).
  Auto-reconnect resumes it when you return.
- **DS touch events** are sent exactly as on Android; current hosts ignore
  them, so the DS touch screen has no effect until a host implements it.
- **Fast-forward (FF)** toggles local state only, matching Android — no
  host consumes it yet.
- **Keyboard events** are defined in the protocol but neither client sends
  them and no host handles them; keyboard input reaches games through the
  host keymaps.
- Subnet probing runs on **Rescan** only (Bonjour runs automatically), to
  avoid sweeping the LAN on every launch.
