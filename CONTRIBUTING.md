# Contributing

Thank you for your interest in improving Sentinel!

## Requirements

- macOS 15.0 or later
- Swift 6 toolchain (Xcode Command Line Tools or Xcode)
- Zero external runtime dependencies — keep it pure native Swift & Apple frameworks

## Development Workflow

```sh
# 1. Lint plist/scripts and run the full Swift test suite (-warnings-as-errors)
make check

# 2. Build the optimized release app bundle (Sentinel.app)
make build

# 3. Verify CLI and signature
./Sentinel.app/Contents/MacOS/Sentinel --version
codesign --verify --strict Sentinel.app

# 4. Install locally into ~/Applications/Sentinel.app
make install
```

## Guidelines

- **Zero compiler warnings**: All builds and tests compile with `-warnings-as-errors`.
- **Stay lightweight**: Prefer native macOS APIs (`Security.framework`, `libproc`, `utmpx`, `sysctlbyname`, `DispatchSource` kqueue, `NSWorkspace`, `CryptoKit`) over spawning subprocesses or polling.
- **No noisy alerts**: Every new detector must follow the shared `RiskThreshold` scale (`Info < 40`, `Warning 40–79`, `Critical >= 80`) and include unit tests proving low false positives.
- **Keep data local**: Never introduce telemetry, external network calls, or privileged background daemons.
- **Tests required**: Add unit tests in `tests/swift_tests.swift` for any new domain logic, parsers, schedule rules, or risk scoring changes.

## Opening a Pull Request

1. Fork the repository and create a descriptive branch (`fix/...`, `feat/...`, `docs/...`).
2. Run `make check` and `make build` locally and ensure both pass cleanly.
3. Keep pull requests focused and explain *why* the change matters.
