# Third-Party Notices

GamePad Remote includes third-party software under the licenses below.
This file must ship with every distributed artifact (Android app,
Windows host, macOS host). Regenerate/verify before each paid
release (`cargo about` for Rust, a Gradle license report for
Android) — this list was compiled 2026-12-15 from the dependency
manifests and crates.io metadata.

## Android app

Apache License 2.0:
- AndroidX (core-ktx, lifecycle, activity-compose, navigation-compose)
- Jetpack Compose (ui, ui-graphics, material3, material-icons-extended)
- CameraX
- Dagger/Hilt
- Kotlin standard library, kotlinx-coroutines
- ZXing core (QR decoding)

MIT License:
- Bouncy Castle (`bcprov-jdk18on`) — SPAKE2-P256, ChaCha20-Poly1305,
  HKDF/HMAC, Ed25519 verification. Copyright (c) 2000-2025 The Legion
  of the Bouncy Castle Inc.

Test-only (not shipped): JUnit 4 (EPL-1.0).

## Windows / Rust host (`host-rs`)

MIT OR Apache-2.0:
- eframe/egui (and ecolor/emath/epaint/egui-winit/egui_glow)
- pakery-core, pakery-crypto, pakery-spake2 (SPAKE2-P256)
- chacha20poly1305, chacha20, poly1305 (RustCrypto)
- p256, hkdf, hmac, sha2, zeroize, getrandom (RustCrypto)
- rand, serde, serde_json, image, local-ip-address
- tray-icon, muda
- qrcode
- windows / windows-sys (Microsoft)

MIT:
- enigo (input injection)
- hostname
- winresource (build-time only)

BSD-3-Clause:
- ed25519-dalek, curve25519-dalek, subtle

MPL-2.0:
- option-ext (transitive via tray-icon → dirs). Used unmodified;
  source available at https://crates.io/crates/option-ext. The
  Mozilla Public License 2.0 text applies to that component only.

Embedded fonts (via egui `epaint_default_fonts`):
- Ubuntu Light — Ubuntu Font Licence 1.0
- Noto Emoji — SIL Open Font License 1.1
- Hack — MIT License and Bitstream Vera License
- emoji-icon-font — MIT License

Unicode License (Unicode-DFS-2016 / Unicode-3.0):
- unicode-ident, icu_* components (transitive)

Linux-only transitive dependencies (GTK/GLib/Pango/ATK LGPL-2.1+,
Cairo LGPL-2.1/MPL-1.1) are not compiled into the Windows or macOS
builds. If a Linux host ever ships, review dynamic-linking and
notice obligations then.

## Apple app (`ios_app`)

- BearSSL subset (`ios_app/Sources/CBearSSL`) — MIT License,
  Copyright (c) Thomas Pornin. Full text in
  `ios_app/Sources/CBearSSL/LICENSE`; keep it and the per-file
  headers intact.
- Apple system frameworks only otherwise (SwiftUI, AppKit,
  CryptoKit, Security). No external Swift packages.

## Notes

- `adb` (Android platform-tools) is invoked if present on the user's
  machine; it is not bundled. Do not bundle it without reviewing
  Google's SDK license redistribution terms.
- ViGEm is not currently used. If multi-controller support adopts
  it: ViGEmClient is MIT, ViGEmBus is BSD-3-Clause.
