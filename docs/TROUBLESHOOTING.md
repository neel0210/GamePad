# PokePad Remote — Troubleshooting

## Common Issues

### 1. Cannot Find Mac on WiFi
- Ensure both the Mac and Android phone are on the **same WiFi subnet** (avoid guest networks with client isolation).
- Verify **Local Network** permission is granted to PokePad Host in macOS *System Settings → Privacy & Security → Local Network*.
- Use the **Manual IP** fallback on Android if mDNS/Bonjour multicast is blocked by your router.

### 2. Video Is Laggy or Stuttering
- Prefer **5 GHz WiFi** over 2.4 GHz.
- Keep the Mac host capturing only the **emulator window** (default) rather than the full 4K/Retina display.
- Lower bitrate or switch resolution from 1080p to 720p in Settings.

### 3. Buttons Not Working in Emulator
- Grant **Accessibility** permission to PokePad Host in macOS *System Settings → Privacy & Security → Accessibility*.
- Ensure the target emulator window is focused and the active key-map profile matches your emulator's configured keyboard shortcuts.

### 4. Bluetooth Mode Has No Video
- By design, Bluetooth (BLE / RFCOMM) does not have sufficient bandwidth for 60 fps H.264 video. Bluetooth mode operates as **Input-Only** (with an optional low-fps JPEG preview). Switch to WiFi for full 60 fps streaming.
