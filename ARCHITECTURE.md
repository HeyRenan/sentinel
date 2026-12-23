# Architecture

Sentinel is a single-process, local-first macOS Away Guard and endpoint security monitor built purely in native Swift and SwiftUI, with zero external dependencies, zero root daemon requirements, and zero outbound telemetry.

## System Topology

```
+-------------------------------------------------------------------+
| macOS Host                                                        |
|                                                                   |
|  +-------------------------------------------------------------+  |
|  | Sentinel.app (Single Process — com.sentinel.ui LaunchAgent) |  |
|  |                                                             |  |
|  |  Engine (background .utility queue)                         |  |
|  |   - PathWatcher (DispatchSource / kqueue, 0% idle CPU)      |  |
|  |   - AuthStreamWatcher (non-blocking `log stream`)           |  |
|  |   - Physical Guard (wake, unlock, USB mount, off-hours boot)|  |
|  |   - TrustInspector (Security.framework + libproc)           |  |
|  |   - SystemProbes (utmpx, sysctlbyname, single-pass lsof)    |  |
|  |   - HashChainLogger (CryptoKit SHA-256 + gzip rotation)     |  |
|  |   - LocalNotifier (UNUserNotificationCenter)                |  |
|  |                                                             |  |
|  |  UI (@MainActor SwiftUI + AppKit MenuBarExtra)              |  |
|  |   - Zero disk polling (live in-memory callbacks)            |  |
|  |   - 1-click Away Mode + configurable work schedule          |  |
|  |   - On-demand Network inspector (polls ONLY while tab visible) |  |
|  |   - Optional PBKDF2-SHA256 + Touch ID panel lock            |  |
|  +-----------------------------+-------------------------------+  |
|                                |                                  |
|                                v                                  |
|        ~/Library/Application Support/Sentinel/data/ (0700 / 0600) |
|         - sentinel.jsonl (SHA-256 hash-chained audit log)         |
|         - sentinel.log (plain-text alert log)                     |
|         - config.json, panel.auth, hidden.json, .boot-alertado    |
|         - evidencias/ (capped 50MB), arquivo/ (gzip archives)     |
+-------------------------------------------------------------------+
```

## Module Layout (`app/Sources/`)

- `Engine/`:
  - `TrustInspector.swift`: In-process `Security.framework` code-signature verification (`SecStaticCode`), `libproc` PID-to-path resolution, package-manager path recognition, `RiskThreshold` (`warning = 40`, `critical = 80`), risk scoring (including away/off-hours boost), and 10-minute incident correlation.
  - `HashChain.swift`: Thread-safe `CryptoKit.SHA256` hash-chain logger with canonical JSON for tamper-evident audit logging, `offhours` metadata persistence, streaming verification, verified gzip rotation preserving `0600` permissions, `sappnd` checks, and bounded retention pruning.
  - `SystemProbes.swift`: Zero-subprocess `sysctlbyname` boot info (`kern.boottime` / `kern.bootsessionuuid`), in-process `utmpx` login session reader, in-process `libproc` tunnel detection, single-pass `lsof +c 0 -nP -iTCP` parser, and macOS posture probes (FileVault, SIP, Gatekeeper, Firewall, SSH, ARD, Wake-on-LAN).
  - `Watchers.swift`: Deduplicated `DispatchSource.makeFileSystemObjectSource` kqueue watcher for LaunchAgents/Daemons, `/etc/hosts`, and `~/.ssh/authorized_keys`, plus non-blocking `log stream` authentication watcher with precompiled regex and clean child reaping.
  - `LocalNotifier.swift`: Native `UNUserNotificationCenter` alert delivery.
  - `SecurityEngine.swift`: Coordinator combining real-time physical access hooks, kernel watchers, and a single coalesced `DispatchSourceTimer` (`leeway: 5s`) with direct in-memory callbacks to `AppStore`.
- `Domain/`: `Models.swift`, `EventCatalog.swift`, `Formatters.swift` (including `WorkSchedule`), `Localization.swift`.
- `Services/`: `DataPaths.swift`, `ConfigRepository.swift`, `DataLoader.swift`, `PasswordAuth.swift`, `ShellRunner.swift`.
- `State/`: `@MainActor` `AppStore` (`AppStore.swift`, `AppStore+Auth.swift`, `AppStore+System.swift`).
- `Components/`: `DesignSystem.swift`, `BrandMark.swift`, `DetailSheet.swift`.
- `App/`: `SentinelApp.swift` (GUI + `--version` / `--verify-chain` CLI), `AppDelegate.swift` (wake/unlock/USB mount observers), `RootView.swift`.
- `Features/`: 4-tab UI (`Summary/`, `Events/`, `Network/`, `Settings/`, `Auth/`).

## Presence & Guard Logic

`WorkSchedule.isGuardArmed(awayMode:hasPassword:isOwnerUnlocked:at:)` evaluates in order:
1. If manual **Away Mode** is active → **Armed**.
2. Else if a panel password is set and the owner is currently unlocked → **Disarmed** (suppresses false alarms while working late).
3. Else → **Armed** whenever the current weekday/time falls outside the configured work schedule (supports overnight shifts).
