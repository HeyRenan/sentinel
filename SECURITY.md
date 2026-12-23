# Security Policy

## Reporting a Vulnerability

If you discover a security vulnerability in Sentinel, please **do not** open a public issue with exploit details.

Instead, report it privately via GitHub Security Advisories for this repository (or contact the maintainer privately) with:
- A concise description of the issue and potential impact
- Steps to reproduce or a minimal proof of concept
- macOS version and Sentinel version (`Sentinel --version`)

You can expect an initial response as quickly as possible and a fix prioritized ahead of regular feature work.

## Threat Model & Scope

Sentinel is a **local-first, unprivileged** macOS defensive monitor focused on detecting:
- Physical / off-hours access while you are away (screen unlock, wake from sleep, off-hours boot, removable USB/external drive mount)
- Persistence changes (`LaunchDaemons`, `LaunchAgents`, `/etc/hosts`, `~/.ssh/authorized_keys`, `crontab` / login hooks)
- Unexpected network exposure (listening TCP ports, inbound connections, reverse tunnels, raw shell/netcat outbound connections)
- Host posture drift (FileVault, SIP, Gatekeeper, Application Firewall, SSH, Screen Sharing, Wake-on-LAN)

### Privacy & Telemetry Guarantee

- **100% local**: Sentinel makes zero outbound network requests, ships zero analytics/telemetry, and requires zero cloud accounts.
- **No root daemon required**: Runs entirely as a single user-space `LaunchAgent` (`com.sentinel.ui`).
- **Private storage**: State and audit logs live under `~/Library/Application Support/Sentinel/data/` with `0700` directory and `0600` file permissions. Panel password hashes are stored in the macOS Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`), with automatic migration from legacy `panel.auth` files.
- **Tamper detection**: While Sentinel is running, `kqueue` watches `config.json` and legacy `panel.auth` and raises a critical alert if either file is modified or deleted outside the app.
- **Tamper-evident audit chain**: `sentinel.jsonl` is sequentially hash-chained with SHA-256 and can be verified anytime with `Sentinel --verify-chain`.
- **Optional OS-level immutability**: `./scripts/protect-logs.sh` applies BSD `sappnd` (append-only) flags to `sentinel.jsonl` and `sentinel.log`. Removing `sappnd` requires macOS Recovery Mode (`chflags nosappnd <file>`).

### Known Limitations

- **User-space process**: Sentinel runs as an unprivileged `LaunchAgent` (`com.sentinel.ui`). Both `root` and anyone with shell access as your own macOS user (including over SSH) can unload (`launchctl bootout`) or terminate it without a password.
- **Local log modification without `sappnd`**: Unless you enable the optional `sudo ./scripts/protect-logs.sh` step, your own user account can rewrite or delete local log files.
- **No off-host alerting yet**: Alerts are currently delivered locally via macOS notifications and the audit log. An optional off-host alert channel (such as SMTP with an app password in Keychain) is not implemented in this beta.
- **Detection, not kernel prevention**: Sentinel does not use a Kernel Extension or Endpoint Security (`eslogger`) entitlement, so it alerts on changes rather than blocking them in the kernel.
- **Rotation and `sappnd`**: Enabling `sappnd` protects active logs from edits or deletion, which also blocks automatic log rotation while the flag is set.
