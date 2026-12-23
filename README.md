# Sentinel

![Sentinel](docs/banner.png)

[![CI](https://github.com/HeyRenan/sentinel/actions/workflows/ci.yml/badge.svg)](https://github.com/HeyRenan/sentinel/actions/workflows/ci.yml)
&nbsp;[![Status: Beta](https://img.shields.io/badge/status-beta-orange.svg)](https://github.com/HeyRenan/sentinel/releases)
&nbsp;[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
&nbsp;[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000.svg)](https://www.apple.com/macos/)
&nbsp;[![Swift 6](https://img.shields.io/badge/Swift-6-F05138.svg)](https://swift.org)

[English](README.md) · [Português](README.pt-BR.md)

A lightweight, single-process macOS Away Guard and endpoint security monitor built in pure native Swift and SwiftUI — see immediately if anyone touched your Mac while you were away, or if anything changed your system's persistence or security posture.

> **Public Beta (`v0.1.0-beta.1`)**: Sentinel is in active public beta. Core monitoring, Away Guard, and SHA-256 audit logging are functional; feedback and bug reports are welcome via [Issues](https://github.com/HeyRenan/sentinel/issues).

No Electron, no Python runtime, no root daemon, single native process, zero telemetry, and no bloat.

![Sentinel Summary](docs/screenshots/summary.png)

## Features

- **Away Guard & Quiet Hours**: configurable work hours and weekdays (including overnight shifts) plus a 1-click **Away mode** toggle from the menu bar or Summary view. Automatically suppressed while your panel is unlocked at your desk.
- **Physical Access Detection**: event-driven (`0%` polling overhead) detection for screen unlocks, wake from sleep, off-hours boots (`kern.boottime` / `kern.bootsessionuuid`), removable USB/external drive mounts, and repeated failed unlock attempts.
- **Real-Time Persistence & Code-Signing Trust**: kernel-level `kqueue` watchers over `/Library/LaunchDaemons`, `/Library/LaunchAgents`, `~/Library/LaunchAgents`, `/etc/hosts`, and `~/.ssh/authorized_keys`, verifying target binaries in-process via `Security.framework` (`Apple`, `Developer ID`, `Ad-hoc`, `Unsigned`, `Invalid`) with 1-click trust rules.
- **System Posture & Quick Hardening**: monitors FileVault, SIP, Gatekeeper, Application Firewall, Remote Login (SSH), Screen Sharing (ARD), and Wake-on-LAN with quick hardening toggles and emergency SSH termination.
- **Process-Attributed Network Inspector**: on-demand **Network** tab (polls only while open) displaying listening ports and TCP connections attributed to process name, PID, and verified signature — with *Reveal in Finder* and *Kill Process* actions.
- **Tamper-Evident Audit Chain & Report Export**: sequential SHA-256 hash chain in `sentinel.jsonl` verifiable in-app or via CLI, optional BSD `sappnd` append-only protection, and plain-text audit report export (`.txt`) with live chain status.
- **Local Panel Lock & Touch ID**: optional lock backed by async PBKDF2-SHA256 (200k iterations, constant-time compare, escalating backoff) and `LocalAuthentication` Touch ID, with auto-lock on screen lock or sleep.
- **Bilingual UI (EN / PT-BR)**: follows your macOS language automatically or lets you override it anytime in **Settings**.

![Sentinel Network Inspector](docs/screenshots/network.png)

## Severity Model

Every detector uses a single unified `0–100` risk scale tuned to eliminate false positives (common VPN clients like `openvpn`/`ovpnagent`/`wireguard-go` and Homebrew scripts on standard web ports `80`/`443`/`8080`/`8443` do not raise noisy alerts):

| Level | Score | Typical Triggers |
|---|---|---|
| **Critical** | `80–100` | Screen unlock while away, `/etc/hosts` or `~/.ssh/authorized_keys` edits, new admin account, SSH/ARD enabled, Firewall disabled, unsigned binary in `/tmp` or `Downloads`, `>= 3` failed unlocks |
| **Warning** | `40–79` | Off-hours boot or wake, external USB mount, new `Developer ID` LaunchAgent, reverse tunnel (`ngrok`, `cloudflared`, `frpc`), `crontab` / login hook edits, non-web shell outbound |
| **Info** | `0–39` | Trusted persistence updates, baseline startup, owner acknowledgments, log rotation |

## Why It's Lightweight

Measured on Apple Silicon (release build):

| Metric | Sentinel |
|---|---|
| Idle CPU | `~0.0%` |
| App bundle size | `~5.0 MB` |
| Background processes | `1` (single user-space `LaunchAgent`) |
| Root daemons | `0` |
| Code-signing / login / boot checks | In-process Apple APIs (`Security.framework`, `utmpx`, `sysctlbyname`) |
| Network inspector overhead | `0%` when tab is closed |

## Installation

### Requirements

- macOS 15.0 or later
- Swift 6 toolchain (Xcode Command Line Tools)

### Build & Install

```bash
git clone https://github.com/HeyRenan/sentinel.git
cd sentinel

# Verify lint checks and Swift tests (-warnings-as-errors)
make check

# Build and install into ~/Applications/Sentinel.app
make install
```

### Optional: Persistent Local Code Signing

Run once before `make install` so macOS Keychain and notification permissions stay bound across rebuilds:

```bash
./scripts/setup-signing.sh
```

### Optional: Append-Only Log Protection

Protect `sentinel.jsonl` and `sentinel.log` with BSD `sappnd` flags (clearing requires macOS Recovery Mode via `chflags nosappnd <file>`):

```bash
sudo ./scripts/protect-logs.sh
```

### Uninstall

```bash
./scripts/uninstall.sh
# Or also remove local data:
./scripts/uninstall.sh --purge-data
```

## CLI

```bash
~/Applications/Sentinel.app/Contents/MacOS/Sentinel --version
~/Applications/Sentinel.app/Contents/MacOS/Sentinel --verify-chain
~/Applications/Sentinel.app/Contents/MacOS/Sentinel --verify-chain --allow-legacy-resets
```

## Development & Tests

```bash
make check   # plutil lint, bash -n scripts/*.sh, and Swift test suite
make build   # build release Sentinel.app (-O, -warnings-as-errors)
make clean   # remove Sentinel.app and .tmp/
```

[Architecture](ARCHITECTURE.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [License](LICENSE)
