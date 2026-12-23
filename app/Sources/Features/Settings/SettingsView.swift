import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: AppStore
    @State private var passwordSheetMode: PasswordSheet.Mode? = nil

    private var weekdayOptions: [(day: Int, label: String, name: String)] {
        [
            (1, tr("S", pt: "D"), tr("Sunday", pt: "Domingo")),
            (2, tr("M", pt: "S"), tr("Monday", pt: "Segunda")),
            (3, tr("T", pt: "T"), tr("Tuesday", pt: "Terça")),
            (4, tr("W", pt: "Q"), tr("Wednesday", pt: "Quarta")),
            (5, tr("T", pt: "Q"), tr("Thursday", pt: "Quinta")),
            (6, tr("F", pt: "S"), tr("Friday", pt: "Sexta")),
            (7, tr("S", pt: "S"), tr("Saturday", pt: "Sábado")),
        ]
    }

    private var standardPollOptions: [(label: String, seconds: Int)] {
        [
            (tr("15 seconds", pt: "15 segundos"), 15),
            (tr("30 seconds", pt: "30 segundos"), 30),
            (tr("1 minute", pt: "1 minuto"), 60),
            (tr("2 minutes", pt: "2 minutos"), 120),
            (tr("5 minutes", pt: "5 minutos"), 300),
        ]
    }

    private var pollOptions: [(label: String, seconds: Int)] {
        let current = store.config.pollSeconds
        if standardPollOptions.contains(where: { $0.seconds == current }) {
            return standardPollOptions
        }
        return (standardPollOptions + [(tr("\(current) seconds", pt: "\(current) segundos"), current)])
            .sorted { $0.seconds < $1.seconds }
    }

    private var ruleCountDetail: String {
        let total = store.config.trustedTeams.count
            + store.config.trustedPaths.count
            + parseCommaList(store.config.ignoredTunnels).count
            + parseCommaList(store.config.ignoredListeners).count
        if total == 0 {
            return tr("No rules configured", pt: "Nenhuma regra configurada")
        }
        return total == 1 ? tr("1 active rule", pt: "1 regra ativa") : tr("\(total) active rules", pt: "\(total) regras ativas")
    }

    private var touchIDSubtitle: String {
        if !store.hasPassword {
            return tr("Set a panel password to enable.", pt: "Defina uma senha do painel para habilitar.")
        }
        if !store.biometricsAvailable {
            return tr("Biometrics unavailable on this Mac.", pt: "Biometria indisponível neste Mac.")
        }
        return tr("Unlock the panel quickly using your fingerprint.", pt: "Desbloqueie o painel rapidamente usando sua digital.")
    }

    private func immediateBinding<Value>(_ keyPath: WritableKeyPath<AppConfig, Value>) -> Binding<Value> {
        Binding(
            get: { store.config[keyPath: keyPath] },
            set: { newValue in
                store.config[keyPath: keyPath] = newValue
                store.saveConfig()
            }
        )
    }

    private func debouncedBinding(_ keyPath: WritableKeyPath<AppConfig, String>) -> Binding<String> {
        Binding(
            get: { store.config[keyPath: keyPath] },
            set: { newValue in
                store.config[keyPath: keyPath] = newValue
                store.scheduleAutoSave()
            }
        )
    }

    private func minutesBinding(_ keyPath: WritableKeyPath<AppConfig, Int>) -> Binding<Date> {
        Binding(
            get: {
                let total = max(0, min(1439, store.config[keyPath: keyPath]))
                let cal = Calendar.current
                return cal.date(bySettingHour: total / 60, minute: total % 60, second: 0, of: Date()) ?? Date()
            },
            set: { date in
                let comps = Calendar.current.dateComponents([.hour, .minute], from: date)
                store.config[keyPath: keyPath] = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                store.saveConfig()
            }
        )
    }

    private func toggleWorkDay(_ weekday: Int) {
        var days = Set(store.config.workDays)
        if days.contains(weekday) {
            if days.count > 1 {
                days.remove(weekday)
            }
        } else {
            days.insert(weekday)
        }
        store.config.workDays = days.sorted()
        store.saveConfig()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.xl) {
                awayGuardSection
                monitoringSection
                privacySection
                trustSection
                securitySection
                aboutSection
            }
            .frame(maxWidth: 760, alignment: .leading)
            .padding(.horizontal, DS.Space.xl)
            .padding(.vertical, DS.Space.lg)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onDisappear {
            store.flushPendingAutoSave()
        }
        .sheet(item: $passwordSheetMode) { mode in
            PasswordSheet(mode: mode, store: store)
        }
    }

    private var awayGuardSection: some View {
        let scheduleDetail: String
        if store.awayMode {
            scheduleDetail = tr("Away mode active", pt: "Modo ausente ativo")
        } else if !store.config.scheduleEnabled {
            scheduleDetail = tr("Disabled", pt: "Desativada")
        } else {
            scheduleDetail = "\(formatHoursMinutes(store.config.workStart))–\(formatHoursMinutes(store.config.workEnd))"
        }

        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(tr("Away Guard", pt: "Vigilância de ausência"), detail: scheduleDetail)
            SettingsCard {
                SettingsRow(
                    icon: "moon.stars.fill",
                    color: .orange,
                    title: tr("Monitor access outside work hours", pt: "Monitorar acessos fora do expediente"),
                    subtitle: tr(
                        "Detects screen unlocks, wake from sleep, boot, and USB/external drive mounts with 0% CPU.",
                        pt: "Detecta desbloqueio de tela, retomada do repouso, boot e conexão de USB/pendrive fora do horário com 0% de CPU."
                    )
                ) {
                    Toggle(tr("Away Guard", pt: "Vigilância de ausência"), isOn: immediateBinding(\.scheduleEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "clock.fill",
                    color: .orange,
                    title: tr("Work hours", pt: "Horário de expediente"),
                    subtitle: tr(
                        "Outside this window, the guard arms automatically.",
                        pt: "Fora desta janela a vigilância é armada automaticamente."
                    )
                ) {
                    HStack(spacing: DS.Space.sm) {
                        DatePicker(tr("Start", pt: "Início"), selection: minutesBinding(\.workStart), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .frame(width: 72)
                        Text(tr("to", pt: "até"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        DatePicker(tr("End", pt: "Fim"), selection: minutesBinding(\.workEnd), displayedComponents: .hourAndMinute)
                            .labelsHidden()
                            .frame(width: 72)
                    }
                    .disabled(!store.config.scheduleEnabled)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "calendar",
                    color: .orange,
                    title: tr("Work days", pt: "Dias de expediente"),
                    subtitle: tr(
                        "Unselected days remain armed for 24 hours.",
                        pt: "Dias fora desta seleção ficam armados durante 24h."
                    )
                ) {
                    HStack(spacing: 4) {
                        ForEach(weekdayOptions, id: \.day) { item in
                            let selected = store.config.workDays.contains(item.day)
                            Button {
                                toggleWorkDay(item.day)
                            } label: {
                                Text(item.label)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(selected ? Color.white : Color.secondary)
                                    .frame(width: 24, height: 24)
                                    .background(
                                        selected ? Color.orange : Color.primary.opacity(0.06),
                                        in: Circle()
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(item.name)
                        }
                    }
                    .disabled(!store.config.scheduleEnabled)
                }
            }
        }
    }

    private var monitoringSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(tr("Monitoring", pt: "Monitoramento"), detail: tr("Real-time native engine", pt: "Motor nativo em tempo real"))
            SettingsCard {
                SettingsRow(
                    icon: "globe",
                    color: .accentColor,
                    title: tr("Language / Idioma", pt: "Idioma / Language"),
                    subtitle: tr("Follows macOS language automatically or overrides it.", pt: "Segue o idioma do macOS automaticamente ou define manualmente.")
                ) {
                    Picker(tr("Language", pt: "Idioma"), selection: immediateBinding(\.language)) {
                        Text(tr("Automatic (macOS)", pt: "Automático (macOS)")).tag(AppLanguage.auto)
                        Text("English").tag(AppLanguage.en)
                        Text("Português (BR)").tag(AppLanguage.pt)
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 162)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "bell.badge.fill",
                    color: .blue,
                    title: tr("macOS notifications", pt: "Notificações do macOS"),
                    subtitle: tr("Sends native alerts when risks or suspicious access are detected.", pt: "Envia alertas nativos ao detectar riscos ou acessos suspeitos.")
                ) {
                    Toggle(tr("macOS notifications", pt: "Notificações do macOS"), isOn: immediateBinding(\.notificationsEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "network",
                    color: .teal,
                    title: tr("Network scan interval", pt: "Intervalo de varredura de rede"),
                    subtitle: tr(
                        "Persistence and authentication use instant kernel events (kqueue).",
                        pt: "Persistência e autenticação usam eventos instantâneos do kernel (kqueue)."
                    )
                ) {
                    Picker(tr("Interval", pt: "Intervalo"), selection: immediateBinding(\.pollSeconds)) {
                        ForEach(pollOptions, id: \.seconds) { option in
                            Text(option.label).tag(option.seconds)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 148)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "door.left.hand.open",
                    color: .orange,
                    title: tr("Sensitive remote-access ports", pt: "Portas sensíveis de acesso remoto"),
                    subtitle: tr("Comma-separated. Increase risk score when exposed.", pt: "Separadas por vírgula. Aumentam o risco quando expostas.")
                ) {
                    SettingsTextField(
                        text: debouncedBinding(\.remotePorts),
                        prompt: "22, 5900, 3389",
                        width: 210,
                        monospaced: true
                    )
                }
            }
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(
                tr("Privacy & lock", pt: "Privacidade e bloqueio"),
                detail: store.hasPassword ? tr("Password protected", pt: "Protegido por senha") : tr("No password", pt: "Sem senha")
            )
            SettingsCard {
                SettingsRow(
                    icon: "key.fill",
                    color: .indigo,
                    title: tr("Panel password", pt: "Senha do painel"),
                    subtitle: store.hasPassword
                        ? tr("Required to open settings and security controls.", pt: "Exigida para abrir configurações e ações de segurança.")
                        : tr("Protect local access to the dashboard with a password.", pt: "Proteja o acesso local ao painel com uma senha.")
                ) {
                    HStack(spacing: DS.Space.sm) {
                        StatusPill(
                            text: store.hasPassword ? tr("Enabled", pt: "Ativa") : tr("Disabled", pt: "Desativada"),
                            color: store.hasPassword ? .green : .secondary
                        )
                        if store.hasPassword {
                            Button(tr("Change...", pt: "Alterar...")) { passwordSheetMode = .change }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            Button(tr("Remove...", pt: "Remover...")) { passwordSheetMode = .remove }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        } else {
                            Button(tr("Set password...", pt: "Definir senha...")) { passwordSheetMode = .create }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                        }
                    }
                }

                SettingsDivider()

                SettingsRow(
                    icon: "touchid",
                    color: .pink,
                    title: tr("Unlock with Touch ID", pt: "Desbloqueio com Touch ID"),
                    subtitle: touchIDSubtitle
                ) {
                    Toggle("Touch ID", isOn: immediateBinding(\.biometricUnlockEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(!store.hasPassword || !store.biometricsAvailable)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "lock.rotation",
                    color: .purple,
                    title: tr("Auto-lock on screen lock or sleep", pt: "Bloquear ao travar ou suspender"),
                    subtitle: tr("Locks the panel automatically when your Mac locks.", pt: "Tranca o painel automaticamente quando o Mac é bloqueado.")
                ) {
                    Toggle(tr("Auto-lock", pt: "Bloqueio automático"), isOn: immediateBinding(\.autoLockOnScreenLock))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .disabled(!store.hasPassword)
                }
            }
        }
    }

    private var trustSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(tr("Trust & exceptions", pt: "Confiança e exceções"), detail: ruleCountDetail)
            SettingsCard {
                SettingsRow(
                    icon: "shield.lefthalf.filled",
                    color: .secondary,
                    title: tr("Ignored tunnels / VPNs", pt: "Túneis / VPNs ignorados"),
                    subtitle: tr("Allowed process names separated by comma.", pt: "Nomes de processos permitidos separados por vírgula.")
                ) {
                    SettingsTextField(
                        text: debouncedBinding(\.ignoredTunnels),
                        prompt: "ex: cloudflared, ngrok",
                        width: 220,
                        monospaced: true
                    )
                }

                SettingsDivider()

                SettingsRow(
                    icon: "antenna.radiowaves.left.and.right",
                    color: .secondary,
                    title: tr("Ignored listening services", pt: "Serviços em escuta ignorados"),
                    subtitle: tr("Local processes allowed to open ports.", pt: "Processos locais liberados para abrir portas.")
                ) {
                    SettingsTextField(
                        text: debouncedBinding(\.ignoredListeners),
                        prompt: "ex: node, caddy",
                        width: 220,
                        monospaced: true
                    )
                }

                SettingsDivider()

                trustedTeamsRow

                SettingsDivider()

                trustedPathsRow
            }
        }
    }

    private var trustedTeamsRow: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(alignment: .center, spacing: DS.Space.md) {
                SettingsIconBadge(systemName: "checkmark.seal.fill", color: .green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Trusted developers", pt: "Desenvolvedores confiáveis"))
                        .font(.callout.weight(.medium))
                    Text(
                        store.config.trustedTeams.isEmpty
                            ? tr("None added — use Trust on any alert or connection.", pt: "Nenhum adicionado — use Confiar em qualquer alerta ou conexão.")
                            : tr("\(store.config.trustedTeams.count) verified Team ID(s).", pt: "\(store.config.trustedTeams.count) Team ID(s) verificado(s).")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !store.config.trustedTeams.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: DS.Space.sm) {
                        ForEach(store.config.trustedTeams, id: \.self) { team in
                            HStack(spacing: 6) {
                                Text(team)
                                    .font(.caption.monospaced().weight(.medium))
                                Button {
                                    store.untrustTeam(team)
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help(tr("Remove \(team) from trust list", pt: "Remover \(team) da confiança"))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.green.opacity(0.11), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.green.opacity(0.25), lineWidth: 0.75))
                        }
                    }
                    .padding(.vertical, 1)
                }
                .padding(.leading, 40)
            }
        }
        .padding(.horizontal, DS.Space.md + 2)
        .padding(.vertical, DS.Space.sm + 3)
    }

    private var trustedPathsRow: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            HStack(alignment: .center, spacing: DS.Space.md) {
                SettingsIconBadge(systemName: "terminal.fill", color: .green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("Trusted binaries", pt: "Binários confiáveis"))
                        .font(.callout.weight(.medium))
                    Text(
                        store.config.trustedPaths.isEmpty
                            ? tr("None added — trust a binary from the inspector.", pt: "Nenhum caminho adicionado — confie em um binário pelo inspetor.")
                            : tr("\(store.config.trustedPaths.count) allowed executable(s).", pt: "\(store.config.trustedPaths.count) executável(is) permitido(s).")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if !store.config.trustedPaths.isEmpty {
                VStack(spacing: DS.Space.xs) {
                    ForEach(store.config.trustedPaths, id: \.self) { path in
                        let name = URL(fileURLWithPath: path).lastPathComponent
                        HStack(spacing: DS.Space.sm) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text(path)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                            Button {
                                store.revealInFinder(path)
                            } label: {
                                Image(systemName: "folder")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help(tr("Reveal in Finder", pt: "Revelar no Finder"))

                            Button(role: .destructive) {
                                store.untrustPath(path)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .help(tr("Remove \(name) from trust list", pt: "Remover \(name) da confiança"))
                        }
                        .padding(.horizontal, DS.Space.sm + 2)
                        .padding(.vertical, 6)
                        .background(
                            Color.primary.opacity(0.035),
                            in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                                .strokeBorder(DS.borderColor.opacity(0.5), lineWidth: 0.75)
                        )
                    }
                }
                .padding(.leading, 40)
            }
        }
        .padding(.horizontal, DS.Space.md + 2)
        .padding(.vertical, DS.Space.sm + 3)
    }

    private var securitySection: some View {
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(tr("Security & audit", pt: "Segurança e auditoria"))

            SettingsCard {
                SettingsRow(
                    icon: "checkmark.shield.fill",
                    color: .green,
                    title: tr("SHA-256 chain integrity", pt: "Integridade da cadeia SHA-256"),
                    subtitle: tr("Validates every record in sentinel.jsonl against tampering.", pt: "Valida todos os registros em sentinel.jsonl contra adulteração.")
                ) {
                    Button {
                        store.verifyIntegrity()
                    } label: {
                        if store.isVerifyingChain {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(tr("Verifying...", pt: "Verificando..."))
                            }
                        } else {
                            Text(tr("Verify chain", pt: "Verificar cadeia"))
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isVerifyingChain)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "lock.doc.fill",
                    color: store.logsProtected ? .green : .orange,
                    title: tr("Append-only protection (sappnd)", pt: "Proteção somente-anexo (sappnd)"),
                    subtitle: store.logsProtected
                        ? tr("Logs are protected by the filesystem against edits or deletion.", pt: "Logs protegidos no sistema de arquivos contra edição ou exclusão.")
                        : tr("Prevents logs from being edited or deleted without Recovery Mode.", pt: "Impede que os logs sejam alterados ou apagados sem Recovery Mode.")
                ) {
                    if store.logsProtected {
                        StatusPill(text: tr("Active", pt: "Ativa"), color: .green)
                    } else {
                        Button(tr("Protect logs", pt: "Proteger logs")) { store.requestProtectLogs() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(store.isTogglingSystem)
                    }
                }

                SettingsDivider()

                SettingsRow(
                    icon: "arrow.triangle.2.circlepath",
                    color: .secondary,
                    title: tr("Native engine", pt: "Motor nativo"),
                    subtitle: store.engineRunning
                        ? tr("Reloads watchers and posture baseline immediately.", pt: "Recarrega watchers e baseline de postura imediatamente.")
                        : tr("Monitoring paused — restart to resume watching.", pt: "Monitoramento pausado — reinicie para retomar a vigília.")
                ) {
                    Button(tr("Restart engine", pt: "Reiniciar motor")) {
                        store.restartEngine()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                SettingsDivider()

                SettingsRow(
                    icon: "folder.fill",
                    color: .secondary,
                    title: tr("Files & view", pt: "Arquivos e visualização"),
                    subtitle: tr("Open local logs or clear only events shown in the dashboard.", pt: "Acesse logs locais ou limpe apenas os eventos exibidos no painel.")
                ) {
                    HStack(spacing: 6) {
                        Button(tr("Open log", pt: "Abrir log")) { store.openLog() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button(tr("Data folder", pt: "Pasta de dados")) { store.openDataFolder() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button(tr("Clear view", pt: "Limpar vista")) { store.requestClearPanel() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }

            SurfaceCard(tone: .red, padding: 0) {
                SettingsRow(
                    icon: "exclamationmark.octagon.fill",
                    color: .red,
                    title: tr("Remote Login (SSH)", pt: "Acesso remoto SSH"),
                    subtitle: tr("Terminates active SSH sessions and disables port 22 immediately.", pt: "Encerra sessões SSH ativas e desativa a porta 22 imediatamente.")
                ) {
                    Button(tr("Disable SSH", pt: "Encerrar SSH"), role: .destructive) {
                        store.requestCutSSH()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(store.isTogglingSystem)
                }
            }
        }
    }

    private var aboutSection: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0-beta.1"
        let bundleID = Bundle.main.bundleIdentifier ?? "com.sentinel.app"

        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(tr("About", pt: "Sobre"))
            SurfaceCard(padding: 0) {
                VStack(spacing: 0) {
                    HStack(spacing: DS.Space.md) {
                        AppLogo(size: 44)
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: DS.Space.sm) {
                                Text("Sentinel")
                                    .font(.headline)
                                StatusPill(text: "v\(version)", color: .accentColor)
                                if version.lowercased().contains("beta") {
                                    StatusPill(text: "Beta", color: .orange)
                                }
                                StatusPill(text: tr("Native Swift engine", pt: "Motor nativo Swift"), color: .secondary)
                            }
                            Text(bundleID)
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(DS.Space.md + 2)

                    Divider().opacity(0.45)

                    HStack(spacing: DS.Space.md) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("Data folder", pt: "Pasta de dados"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(store.paths.dataDir.path)
                                .font(.caption.monospaced())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                        Button {
                            store.copyToClipboard(store.paths.dataDir.path)
                        } label: {
                            Label(tr("Copy", pt: "Copiar"), systemImage: "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.horizontal, DS.Space.md + 2)
                    .padding(.vertical, DS.Space.sm + 2)
                }
            }
        }
    }
}

private struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        SurfaceCard(padding: 0) {
            VStack(spacing: 0) {
                content()
            }
        }
    }
}

private struct SettingsDivider: View {
    var body: some View {
        Divider()
            .opacity(0.45)
            .padding(.leading, 56)
    }
}

private struct SettingsIconBadge: View {
    let systemName: String
    let color: Color

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 28, height: 28)
            .background(
                color.opacity(0.14),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }
}

private struct SettingsRow<Trailing: View>: View {
    let icon: String
    let color: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.md) {
            SettingsIconBadge(systemName: icon, color: color)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(minWidth: 0, alignment: .leading)

            Spacer(minLength: DS.Space.md)

            trailing()
                .fixedSize()
        }
        .padding(.horizontal, DS.Space.md + 2)
        .padding(.vertical, DS.Space.sm + 3)
    }
}

private struct SettingsTextField: View {
    @Binding var text: String
    let prompt: String
    var width: CGFloat = 210
    var monospaced: Bool = false

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(monospaced ? .callout.monospaced() : .callout)
            .padding(.horizontal, 9)
            .frame(width: width, height: 28)
            .background(
                Color(nsColor: .textBackgroundColor),
                in: RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .strokeBorder(DS.borderColor, lineWidth: 0.75)
            )
    }
}
