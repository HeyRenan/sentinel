# Sentinel

![Sentinel](docs/banner.png)

[![CI](https://github.com/HeyRenan/sentinel/actions/workflows/ci.yml/badge.svg)](https://github.com/HeyRenan/sentinel/actions/workflows/ci.yml)
&nbsp;[![Status: Beta](https://img.shields.io/badge/status-beta-orange.svg)](https://github.com/HeyRenan/sentinel/releases)
&nbsp;[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
&nbsp;[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000.svg)](https://www.apple.com/macos/)
&nbsp;[![Swift 6](https://img.shields.io/badge/Swift-6-F05138.svg)](https://swift.org)

[English](README.md) · [Português](README.pt-BR.md)

A lightweight, single-process macOS Away Guard and endpoint security monitor written in native Swift and SwiftUI. It tells you if someone touched your Mac outside work hours or changed its persistence and security posture.

> **Public Beta (`v0.1.0-beta.1`)**: Sentinel is in active public beta. Core monitoring, Away Guard, and SHA-256 audit logging are functional; feedback and bug reports are welcome via [Issues](https://github.com/HeyRenan/sentinel/issues).

No Electron, no Python runtime, no root daemon, and no telemetry.

![Sentinel Summary](docs/screenshots/summary.png)

## Why I Built This

I built Sentinel after running into concerns about unexpected access involving SSH and Wake-on-LAN on my own Mac. I wanted one small menu bar app that answers a simple question: did anyone touch or access this machine while I was away?

Along the way I deliberately cut features that added noise or unnecessary surface area: active LAN/ARP subnet scanning, background screen-capture loops, and a privileged root daemon. Keeping Sentinel as a single unprivileged Swift process makes it quieter to run and easier to audit.

## Features

- **Away Guard & Quiet Hours**: configurable work hours and weekdays (including overnight shifts) plus a 1-click **Away mode** toggle from the menu bar or Summary view. Automatically suppressed while your panel is unlocked at your desk.
- **Physical Access Detection**: event-driven (`0%` polling overhead) detection for screen unlocks, wake from sleep, off-hours boots (`kern.boottime` / `kern.bootsessionuuid`), removable USB/external drive mounts, and repeated failed unlock attempts.
- **Real-Time Persistence & Code-Signing Trust**: kernel-level `kqueue` watchers over `/Library/LaunchDaemons`, `/Library/LaunchAgents`, `~/Library/LaunchAgents`, `/etc/hosts`, and `~/.ssh/authorized_keys`, verifying target binaries in-process via `Security.framework` (`Apple`, `Developer ID`, `Ad-hoc`, `Unsigned`, `Invalid`) with 1-click trust rules.
- **System Posture & Quick Hardening**: monitors FileVault, SIP, Gatekeeper, Application Firewall, Remote Login (SSH), Screen Sharing (ARD), and Wake-on-LAN with quick hardening toggles and emergency SSH termination.
- **Process-Attributed Network Inspector**: on-demand **Network** tab (polls only while open) displaying listening ports and TCP connections attributed to process name, PID, and verified signature — with *Reveal in Finder* and *Kill Process* actions.
- **Tamper-Evident Audit Chain & Report Export**: sequential SHA-256 hash chain in `sentinel.jsonl` verifiable in-app or via CLI, optional BSD `sappnd` append-only protection, and plain-text audit report export (`.txt`) with live chain status.
- **Local Panel Lock & Touch ID**: optional lock backed by async PBKDF2-SHA256 (200k iterations, constant-time compare, escalating backoff) stored in the macOS Keychain, with `LocalAuthentication` Touch ID, auto-lock on screen lock or sleep, and critical `kqueue` alerts if `config.json` or legacy `panel.auth` is modified or deleted outside the app.
- **Bilingual UI (EN / PT-BR)**: follows your macOS language automatically or lets you override it anytime in **Settings**.

![Sentinel Network Inspector](docs/screenshots/network.png)

## Severity Model

Every detector uses a single unified `0–100` risk scale tuned to eliminate false positives (common VPN clients like `openvpn`/`ovpnagent`/`wireguard-go` and Homebrew scripts on standard web ports `80`/`443`/`8080`/`8443` do not raise noisy alerts):

| Level | Score | Typical Triggers |
|---|---|---|
| **Critical** | `80–100` | Screen unlock while away, `/etc/hosts` or `~/.ssh/authorized_keys` edits, new admin account, SSH/ARD enabled, Firewall disabled, unsigned binary in `/tmp` or `Downloads`, `>= 3` failed unlocks |
| **Warning** | `40–79` | Off-hours boot or wake, external USB mount, new `Developer ID` LaunchAgent, reverse tunnel (`ngrok`, `cloudflared`, `frpc`), `crontab` / login hook edits, non-web shell outbound |
| **Info** | `0–39` | Trusted persistence updates, baseline startup, owner acknowledgments, log rotation |

## Threat Model & Limitations

Sentinel is a local, unprivileged detection tool, not a kernel-level security suite:

- **Can be stopped by your user or `root`**: Because it runs as a user-space `LaunchAgent`, both `root` and anyone with shell access as your own macOS user (including over SSH) can unload or terminate it without a password.
- **Local logs require `sappnd` for immutability**: Without the optional `sudo ./scripts/protect-logs.sh` step, your user account can edit or delete `sentinel.jsonl`.
- **No off-host alerting yet**: Alerts stay local via macOS notifications and log files; an optional off-host channel (e.g. SMTP with an app password in Keychain) is not implemented in this beta.
- **Config tamper detection works while running**: `kqueue` raises a critical alert if `config.json` or legacy `panel.auth` changes externally while Sentinel is active.

See [SECURITY.md](SECURITY.md) for full details.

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
