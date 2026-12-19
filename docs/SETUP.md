# Setup Guide

## 1. Start the Desktop Host

1. Open **GamePad Host** on macOS (`GamePadHost.app`) or Windows (`gamepad-host.exe`).
2. **macOS**: Grant **Accessibility** permission in *System Settings → Privacy & Security → Accessibility* so input events reach your active game window, and allow **Local Network** access if prompted.
3. **Windows**: Allow TCP/UDP port `47890` on your **Private** Windows Defender Firewall profile (or click **Check** in the UI).
4. Click **Start Host** / ensure the host is listening and displaying its pairing QR code and 6-digit PIN.

## 2. Pair Your Android or iOS Device

1. Connect your phone and computer to the same Wi-Fi network (avoid AP/guest client isolation).
2. Open **GamePad Remote** on Android or iOS (build the iOS app from `ios-app/` in Xcode; see its README):
   - Tap **Scan QR code** (camera permission is requested on first scan) to pair using the v2 128-bit QR secret, **or**
   - Select your discovered host under `_gamepad._tcp` (or enter its LAN IP manually) and enter the host's 6-digit PIN.
3. Pairing is closed by default: click **Open pairing** (or **New PIN**) on the host first. Secrets expire after 300 seconds, and 5 failed attempts close pairing until you reopen it on the host.

## 3. Play

- Pick your layout profile (Switch, NDS, GBA, GB/GBC) and preferred keymap profile (`mGBA`, `melonDS`, `OpenEmu`, `Ryujinx`, `NX`, etc.).
- Clipboard sync is **off by default** and opt-in in client Settings (2 KB effective wire cap).
- To disconnect and clear active session keys immediately, click **Disconnect** or use the host's emergency stop control.
