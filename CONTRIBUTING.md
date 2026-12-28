# Contributing

Contributions are welcome. Report vulnerabilities privately first
(see `SECURITY.md`). For bug reports, include your Android version,
host OS (Windows or macOS), connection type (Wi-Fi or USB), and the
diagnostics log export if the app offers one.

## Development conventions

- Keep the protocol versioned: every message carries the protocol
  version, and older receivers/apps must fail gracefully.
- Add unit tests for parsers and engines (layout parser, macro
  engine, transport state logic).
- Test latency on real devices across Wi-Fi 5 GHz and 2.4 GHz before
  releasing transport changes.
