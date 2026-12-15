# Troubleshooting

## Can't find host on Android
- Confirm phone and computer are on the same LAN subnet (no guest Wi-Fi / client isolation / VPN routing LAN traffic away).
- **macOS**: Verify *System Settings → Privacy & Security → Local Network* is enabled for `GamePad Host`.
- **Windows**: Allow incoming TCP & UDP on port `47890` for **Private** network in Windows Defender Firewall.
- Tap **Enter IP manually** on the Android Home screen and enter the LAN IP shown in the host app.

## Buttons or sticks don't respond in game
- **macOS**: Grant Accessibility permission to `GamePad Host` in *System Settings → Privacy & Security → Accessibility*, then toggle **Start / Pause input** if paused.
- Make sure the target emulator/game window is focused in the foreground.
- Verify the active host **Keymap** matches your emulator's keyboard bindings.

## Pairing rejected / Locked out
- Pairing is closed by default — click **Open pairing** (or **New PIN**) on the host; secrets expire after **300 seconds** and pairing closes after 5 failed attempts.
- After **5 failed attempts**, pairing rotates secrets and locks for **30 seconds**. Refresh the QR/PIN on the host before retrying.
- QR codes from older Protocol v1 hosts (`pin=` only) are rejected; ensure both desktop host and Android app are on Protocol v2 (`v0.10+`).

## Reconnect fails after host revoke or storage reset
- If the host revoked trust or Android Keystore invalidated the local key, remove/forget the host card on Android and pair again.

## Camera permission denied
- You do not need camera permission to pair — choose **Enter PIN instead** on the permission screen and enter the host's 6-digit PIN.
