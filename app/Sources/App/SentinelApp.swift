import AppKit
import SwiftUI

@main
struct SentinelEntry {
    static func main() {
        let args = Array(CommandLine.arguments.dropFirst())
        if let first = args.first {
            if first == "--version" || first == "-V" {
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0-beta.1"
                print("sentinel \(version)")
                exit(0)
            }
            if first == "--verify-chain" {
                let rest = Array(args.dropFirst())
                let allowLegacy = rest.contains("--allow-legacy-resets")
                let pathArgs = rest.filter { $0 != "--allow-legacy-resets" }
                let target = pathArgs.first.map { URL(fileURLWithPath: $0) } ?? DataPaths().jsonlFile
                let (line, code) = HashChain.formatCLI(HashChain.verify(at: target, allowLegacyResets: allowLegacy))
                print(line)
                exit(code)
            }
        }
        SentinelApp.main()
    }
}

struct SentinelApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView(store: store, openWindow: {
                let opener = openWindow
                store.setMainWindowOpener { opener(id: "main") }
                store.openMainWindow()
            })
        } label: {
            Image(
                nsImage: SentinelBrandMark.menuBarImage(
                    hasAlert: store.summary.hasUnackedCritical || store.summary.hasUnackedWarning,
                    isInactive: !store.engineRunning
                )
            )
            .accessibilityLabel("Sentinel")
        }
        .menuBarExtraStyle(.window)

        Window("Sentinel", id: "main") {
            RootView()
                .frame(minWidth: 920, minHeight: 600)
                .onAppear {
                    let opener = openWindow
                    store.setMainWindowOpener { opener(id: "main") }
                    store.applyDockPolicy(isWindowVisible: true)
                    store.updateLiveNetworkTimer()
                }
        }
        .defaultSize(width: 1100, height: 700)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button(tr("Settings...", pt: "Configurações...")) {
                    store.selectedPage = .config
                    store.openMainWindow()
                }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(!store.authed)
            }
            CommandMenu(tr("Navigate", pt: "Navegar")) {
                Button(Page.resumo.displayName) { store.selectedPage = .resumo }
                    .keyboardShortcut("1", modifiers: .command)
                    .disabled(!store.authed)
                Button(Page.eventos.displayName) { store.selectedPage = .eventos }
                    .keyboardShortcut("2", modifiers: .command)
                    .disabled(!store.authed)
                Button(Page.rede.displayName) { store.selectedPage = .rede }
                    .keyboardShortcut("3", modifiers: .command)
                    .disabled(!store.authed)
                Button(Page.config.displayName) { store.selectedPage = .config }
                    .keyboardShortcut("4", modifiers: .command)
                    .disabled(!store.authed)
                Divider()
                Button(tr("Refresh now", pt: "Atualizar agora")) { store.forceReload(notify: true) }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(!store.authed || store.isReloading)
                if store.hasPassword {
                    Button(tr("Lock panel", pt: "Bloquear painel")) { store.lockNow() }
                        .keyboardShortcut("l", modifiers: .command)
                        .disabled(!store.authed)
                }
            }
        }
    }
}

private struct MenuBarPopoverView: View {
    @ObservedObject var store: AppStore
    let openWindow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: DS.Space.md) {
                AppLogo(size: 32)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        StatusDot(color: store.authed ? store.statusColor : .secondary, size: 7)
                        Text(store.authed ? store.statusWord : (store.config.onboarded ? tr("Sentinel locked", pt: "Sentinel bloqueado") : tr("Setup pending", pt: "Configuração pendente")))
                            .font(.subheadline.weight(.semibold))
                    }
                    if store.authed {
                        Text(
                            store.summary.unackedAlertCount > 0
                                ? tr("\(store.summary.unackedAlertCount) pending alert(s)", pt: "\(store.summary.unackedAlertCount) alerta(s) pendente(s)")
                                : (store.awayMode ? tr("Away mode active", pt: "Modo ausente ativo") : tr("Updated at \(formatTimePart(Formatters.timestamp.string(from: store.updated)))", pt: "Atualizado às \(formatTimePart(Formatters.timestamp.string(from: store.updated)))"))
                        )
                        .font(.caption)
                        .foregroundStyle((store.summary.unackedAlertCount > 0 || store.awayMode) ? .orange : .secondary)
                    } else {
                        Text(store.awayMode ? tr("Away mode active · locked", pt: "Modo ausente ativo · bloqueado") : tr("Authenticate to open dashboard", pt: "Autentique-se para abrir o painel"))
                            .font(.caption)
                            .foregroundStyle(store.awayMode ? .orange : .secondary)
                    }
                }

                Spacer()

                Button(store.authed ? tr("Open", pt: "Abrir") : tr("Unlock", pt: "Desbloquear")) {
                    openWindow()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(DS.Space.md + 2)

            if store.authed {
                Divider()

                VStack(spacing: 6) {
                    postureRow(tr("Native engine", pt: "Motor nativo"), ok: store.engineRunning, value: store.engineRunning ? tr("Active", pt: "Ativo") : tr("Paused", pt: "Pausado"))
                    if let posture = store.posture {
                        if let fw = posture.firewall, fw != "desconhecido" {
                            let fwOn = store.toggleOverride["firewall"] ?? (fw == "on")
                            postureRow("Firewall", ok: fwOn, value: fwOn ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"))
                        }
                        if let ssh = store.toggleOverride["ssh"] ?? posture.ssh {
                            postureRow(tr("Remote Login (SSH)", pt: "Acesso remoto (SSH)"), ok: !ssh, value: ssh ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"))
                        }
                    }
                }
                .padding(.horizontal, DS.Space.md + 2)
                .padding(.vertical, DS.Space.sm + 2)

                Divider()

                let recent = Array(store.summary.recentAlerts.prefix(3))
                VStack(alignment: .leading, spacing: DS.Space.sm) {
                    SectionHeader(tr("Recent alerts", pt: "Alertas recentes")) {
                        if !recent.isEmpty {
                            Button(tr("See all", pt: "Ver todos")) {
                                store.eventFilter = 1
                                store.selectedPage = .eventos
                                openWindow()
                            }
                            .buttonStyle(.link)
                            .font(.caption)
                        }
                    }

                    if recent.isEmpty {
                        Text(tr("No recent alerts recorded.", pt: "Nenhum alerta recente registrado."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.vertical, DS.Space.xs)
                    } else {
                        VStack(spacing: DS.Space.xs) {
                            ForEach(recent) { event in
                                Button {
                                    store.selectedEventID = event.id
                                    store.eventFilter = 0
                                    store.selectedPage = .eventos
                                    openWindow()
                                } label: {
                                    HStack(spacing: DS.Space.sm) {
                                        StatusDot(color: event.severityColor, size: 6)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(event.humanTitle)
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(formatRelativeTime(event.ts)) · \(event.cleanSubtitle)")
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 4)
                                    .padding(.horizontal, 6)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(DS.Space.md + 2)
            }

            Divider()

            HStack(spacing: DS.Space.sm) {
                if store.config.onboarded {
                    Button {
                        store.toggleAwayMode()
                    } label: {
                        Label(
                            store.awayMode ? tr("I'm back", pt: "Voltei") : tr("Away", pt: "Ausente"),
                            systemImage: store.awayMode ? "sun.max.fill" : "moon.stars.fill"
                        )
                        .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tint(store.awayMode ? .orange : nil)
                }

                if store.authed {
                    Button {
                        store.pauseToggle()
                    } label: {
                        Label(
                            store.engineRunning ? tr("Pause", pt: "Pausar") : tr("Resume", pt: "Ativar"),
                            systemImage: store.engineRunning ? "pause.fill" : "play.fill"
                        )
                        .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    if store.hasPassword {
                        Button {
                            store.lockNow()
                        } label: {
                            Image(systemName: "lock.fill")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(tr("Lock panel", pt: "Bloquear painel"))
                    }
                }

                Spacer()

                Button(tr("Quit", pt: "Sair")) {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, DS.Space.md + 2)
            .padding(.vertical, DS.Space.sm + 2)
            .background(.regularMaterial)
        }
        .frame(width: 320)
    }

    private func postureRow(_ label: String, ok: Bool, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 5) {
                StatusDot(color: ok ? .green : .orange, size: 6)
                Text(value)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ok ? Color.primary : Color.orange)
            }
        }
    }
}
