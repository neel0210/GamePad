# Privacy

GamePad Remote is designed to work entirely on your local network.

- **LAN-only traffic.** Controller and keyboard/mouse input goes directly
  between your phone and your paired computer on your local Wi-Fi (or over
  USB). Sessions are authenticated and encrypted (SPAKE2-P256 pairing,
  ChaCha20-Poly1305). There is no GamePad server, account, advertising,
  analytics, or telemetry.
- **Clipboard sync is opt-in and user-triggered.** If you enable it in
  Settings, clipboard text (up to 4 KB) is sent to your paired computer
  only when you explicitly share it, over the encrypted session. It is
  off by default.
- **Update checks.** The GitHub build can check GitHub Releases for a
  newer version. Automatic checks are off by default; you can enable
  them in Settings or check manually. A check reveals your IP address
  and app version to GitHub, as with any web request. Store builds do
  not include the self-updater and never contact GitHub.
- **Camera.** Used only to scan the pairing QR code, if you choose that
  pairing method. No images are stored or sent anywhere.
- **Stored data.** Pairing keys for trusted hosts and your settings are
  stored only on your device. Android backup of app data is disabled.
