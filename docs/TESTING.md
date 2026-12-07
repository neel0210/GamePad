# PokePad Remote — Manual & Emulator Test Checklist

## 1. Automated Tests
- **Android Unit + Loopback Integration:**
  ```bash
  cd android-app
  ./gradlew testDebugUnitTest
  ```
- **macOS Unit Tests:**
  ```bash
  cd mac-host
  swift test
  ```

## 2. Network & Transport Matrix
- [ ] **WiFi 5 GHz:** Verify 60 fps 720p stream, input-to-action latency `< 40 ms` in Debug Overlay.
- [ ] **WiFi 2.4 GHz:** Verify adaptive bitrate steps down smoothly without freezing; keyframe recovery triggers on loss.
- [ ] **Bluetooth-Only Mode:** Verify "Bluetooth Input-Only Mode" banner appears, input-to-action `< 60 ms`, and one-tap **Switch to WiFi** works when LAN is available.
- [ ] **Network Drop & Recovery:** Toggle WiFi off for 5 s and back on; verify Foreground Service reconnects with exponential backoff (`1s → 2s → 4s`).

## 3. Device & Lifecycle Matrix
- [ ] **Screen Rotation:** Rotate Android phone portrait ↔ landscape; verify `SurfaceView` re-scales with aspect ratio preserved.
- [ ] **Phone Sleep / Wake:** Lock phone for 30 s, unlock; verify session resumes cleanly.
- [ ] **Mac Sleep / Wake:** Verify "Keep Mac awake while connected" prevents idle display sleep during active play; closing lid/waking cleanly resets or reconnects.
- [ ] **Emulator Window Closed & Reopened:** Close emulator window while streaming, reopen it; verify Mac host re-acquires window or falls back cleanly without crashing.

## 4. Emulator & Pokemon End-to-End Verification (macOS)
- [ ] **mGBA (GBA — e.g., Pokemon Emerald / FireRed):**
  - Default window capture active, D-pad diagonal movement, Auto-Run (B), Turbo A, Fast-Forward, Save/Load State slot end-to-end.
- [ ] **melonDS (NDS — e.g., Pokemon HeartGold / Platinum):**
  - NDS layout with bottom touch surface mapped accurately; X/Y menu shortcuts work.
- [ ] **OpenEmu (GB/GBC/GBA):**
  - Key-map profile (`OpenEmu`) maps A/B/Start/Select; Save/Load State verified.
