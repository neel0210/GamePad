# Changelog

All notable changes to GamePad Remote are documented here. The format is
based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and
this project adheres to [Semantic Versioning](https://semver.org/)
once it reaches 1.0.

## [Unreleased]

### Added

- Unified into a single build; some capabilities unlock with a
  license key entered in the app.

### Versioning

Components are currently versioned independently while converging on 1.0:

- **Apple app (`ios_app/` — iPhone, iPad, macOS):** `1.0.1` (build `2`)
- **Rust host (`host-rs/` — Windows & macOS):** `0.10.0`
- **Protocol:** see [`protocol/PROTOCOL.md`](protocol/PROTOCOL.md) for wire compatibility.

## Earlier history

Releases up to v0.29 were published from the public
[GamePad](https://github.com/neel0210/GamePad) repository (MIT),
which is now in maintenance mode. See that repository's releases for
the free-edition history:

- v0.29, v0.28, v0.27, v0.26, v0.25, v0.24, v0.23, v0.22, v0.21,
  v0.11, v0.10
