# Privacy Policy — GamePad Remote

_Last updated: 2026-12-28._

GamePad Remote turns your phone into a gamepad and keyboard/mouse
remote for your own Windows or macOS computer. Controller input goes
directly from your phone to your computer over your local network
(Wi-Fi or USB), encrypted end-to-end. Input is never sent to any
server operated by the developer.

## Data we collect

- No accounts
- No analytics or telemetry
- No advertising

The one exception is license activation, described below. If you
never enter a license key, the app makes no connection to the
developer's server.

## License activation

Some capabilities are unlocked with a license key. When you activate
a key — and periodically afterwards, to confirm the key is still
valid — the app contacts the developer's license server over HTTPS
and sends:

- The license key you entered
- A device identifier (derived from the Android ID on Android, or an
  equivalent per-device identifier on other platforms), used to bind
  the license to your devices and enforce copy limits
- Platform (for example, "android")
- Device name (manufacturer and model)
- App version

The server responds with a signed, device-bound lease that the app
stores locally. The app also keeps a connection open to the server
while activated so a revoked or suspended license takes effect
promptly; that connection identifies itself with the license ID and
the same device identifier. Deactivating sends the same fields one
final time so the device slot is released.

No controller input, pairing secrets, or personal files are sent to
the license server.

## Permissions and why they are needed

- **Internet / network state / Wi-Fi state** — discover and connect
  to the GamePad host app on your computer over your local network,
  check for updates, and contact the license server if you activate
  a key.
- **Change Wi-Fi multicast state** — receive host discovery
  announcements (mDNS) on the local network.
- **Foreground service (connected device)** — keep the controller
  session alive while you play.
- **Vibrate** — haptic feedback on button presses.
- **Wake lock** — keep the screen/session awake during play.
- **Camera** — scan the pairing QR code shown by the host app.
  Camera frames are processed on-device for QR decoding only; nothing
  is recorded or transmitted.
- **Post notifications** — show the ongoing session notification.
- **Request install packages** — install app updates you explicitly
  download and confirm in the app.

## Pairing and encryption

Pairing uses a QR code or PIN with SPAKE2; session traffic is
encrypted with ChaCha20-Poly1305. Pairing secrets and trusted-device
identities are stored only on your phone and your computer.

## Contact

Questions about this policy: open an issue on the GamePad repository.
