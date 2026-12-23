import AppKit
import Darwin
import Foundation
import SwiftUI
import UniformTypeIdentifiers

extension AppStore {
    var postureCards: [PostureCard] {
        var cards: [PostureCard] = [
            PostureCard(
                icon: engineRunning ? "cpu" : "pause.circle",
                title: tr("Native engine", pt: "Motor nativo"),
                value: engineRunning ? tr("Active", pt: "Ativo") : tr("Paused", pt: "Pausado"),
                color: engineRunning ? .green : .orange,
                isRisk: !engineRunning,
                page: engineRunning ? .eventos : nil,
                toggleKey: !engineRunning ? "engine" : nil
            )
        ]
        guard let posture else {
            cards.append(
                PostureCard(icon: "clock", title: tr("System posture", pt: "Postura do sistema"), value: tr("Collecting...", pt: "Coletando..."), color: .secondary)
            )
            return cards
        }
        if let fw = posture.firewall {
            if fw == "desconhecido" && toggleOverride["firewall"] == nil {
                cards.append(PostureCard(icon: "lock.shield", title: "Firewall", value: tr("Unavailable", pt: "Indisponível"), color: .secondary))
            } else {
                let isOn = toggleOverride["firewall"] ?? (fw == "on")
                cards.append(PostureCard(
                    icon: "lock.shield", title: "Firewall",
                    value: isOn ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"),
                    color: isOn ? .green : .red, isRisk: !isOn, toggleKey: "firewall", toggleOn: isOn
                ))
            }
        }
        if let fv = posture.filevault {
            cards.append(PostureCard(
                icon: "lock.doc", title: "FileVault",
                value: fv ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"),
                color: fv ? .green : .red, isRisk: !fv
            ))
        }
        if let sip = posture.sip {
            cards.append(PostureCard(
                icon: "checkmark.shield", title: tr("Integrity (SIP)", pt: "Integridade (SIP)"),
                value: sip ? tr("Enabled", pt: "Ativa") : tr("Disabled", pt: "Desativada"),
                color: sip ? .green : .red, isRisk: !sip
            ))
        }
        if let gk = posture.gatekeeper {
            cards.append(PostureCard(
                icon: "hand.raised", title: "Gatekeeper",
                value: gk ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"),
                color: gk ? .green : .orange, isRisk: !gk
            ))
        }
        if let ssh = toggleOverride["ssh"] ?? posture.ssh {
            cards.append(PostureCard(
                icon: "terminal", title: tr("Remote Login (SSH)", pt: "Acesso remoto (SSH)"),
                value: ssh ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"),
                color: ssh ? .red : .green, isRisk: ssh, toggleKey: "ssh", toggleOn: ssh
            ))
        }
        if let ard = toggleOverride["ard"] ?? posture.ard {
            cards.append(PostureCard(
                icon: "display", title: tr("Screen Sharing", pt: "Compartilhar tela"),
                value: ard ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"),
                color: ard ? .red : .green, isRisk: ard, toggleKey: "ard", toggleOn: ard
            ))
        }
        if let womp = toggleOverride["womp"] ?? posture.womp {
            cards.append(PostureCard(
                icon: "powerplug", title: "Wake-on-LAN",
                value: womp ? tr("Enabled", pt: "Ativo") : tr("Disabled", pt: "Desativado"),
                color: womp ? .orange : .green, isRisk: womp, toggleKey: "womp", toggleOn: womp
            ))
        }
        return cards
    }

    var postureHealthSummary: (healthy: Int, total: Int) {
        let checks = postureCards.filter { $0.color != .secondary }
        let healthy = checks.filter { !$0.isRisk }.count
        return (healthy, checks.count)
    }

    func setToggle(_ key: String, on: Bool) {
        guard !isTogglingSystem else { return }
        let cmd: String
        switch key {
        case "ssh":
            cmd = on
                ? "/bin/launchctl enable system/com.openssh.sshd && /bin/launchctl bootstrap system /System/Library/LaunchDaemons/ssh.plist"
                : "/bin/launchctl bootout system /System/Library/LaunchDaemons/ssh.plist && /bin/launchctl disable system/com.openssh.sshd"
        case "womp":
            cmd = "/usr/bin/pmset -a womp \(on ? 1 : 0)"
        case "firewall":
            cmd = "/usr/libexec/ApplicationFirewall/socketfilterfw --setglobalstate \(on ? "on" : "off")"
        case "ard":
            cmd = on
                ? "/bin/launchctl enable system/com.apple.screensharing && /bin/launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.screensharing.plist"
                : "/bin/launchctl bootout system /System/Library/LaunchDaemons/com.apple.screensharing.plist && /bin/launchctl disable system/com.apple.screensharing"
        default:
            return
        }
        isTogglingSystem = true
        toggleOverride[key] = on
        toggleAt[key] = Date().timeIntervalSince1970
        let paneURL = URL(string: settingsPane(key))
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                runPrivilegedShell(cmd)
            }.value
            isTogglingSystem = false
            if result.exitCode != 0 {
                toggleOverride[key] = nil
                toggleAt[key] = nil
                if !isPrivilegedCancel(result.stderr) {
                    let reason = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    let detail = reason.isEmpty ? "" : "\n\n\(reason.prefix(180))"
                    alertNotice = AlertNotice(
                        title: tr("Change blocked by macOS", pt: "Alteração bloqueada pelo macOS"),
                        message: tr(
                            "The system restricts this change outside System Settings.\(detail)",
                            pt: "O sistema restringe esta alteração fora dos Ajustes do Sistema.\(detail)"
                        ),
                        actionTitle: tr("Open Settings", pt: "Abrir Ajustes"),
                        actionURL: paneURL
                    )
                } else {
                    bringToFront()
                }
            } else {
                bringToFront()
                showToast(tr("Change applied", pt: "Alteração aplicada"))
            }
            engine.refreshNow()
        }
    }

    private func settingsPane(_ key: String) -> String {
        switch key {
        case "ssh", "ard": return "x-apple.systempreferences:com.apple.Sharing-Settings.extension"
        case "firewall":   return "x-apple.systempreferences:com.apple.Network-Settings.extension"
        case "womp":       return "x-apple.systempreferences:com.apple.Battery-Settings.extension"
        default:           return "x-apple.systempreferences:"
        }
    }

    func requestCutSSH() { pendingConfirm = .cutSSH }
    func requestClearPanel() { pendingConfirm = .clearPanel }
    func requestProtectLogs() { pendingConfirm = .protectLogs }
    func requestKillProcess(pid: Int32, name: String) { pendingConfirm = .killProcess(pid: pid, name: name) }

    func runConfirmedAction(_ action: ConfirmAction) {
        switch action {
        case .cutSSH:
            performCutSSH()
        case .clearPanel:
            performClearPanel()
        case .protectLogs:
            performProtectLogs()
        case .killProcess(let pid, let name):
            performKillProcess(pid: pid, name: name)
        }
    }

    private func performKillProcess(pid: Int32, name: String) {
        guard pid > 1, pid != getpid() else { return }
        if kill(pid, SIGTERM) == 0 {
            showToast(tr("Termination signal sent to \(name) (PID \(pid))", pt: "Sinal enviado para encerrar \(name) (PID \(pid))"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.refreshLiveNetwork()
            }
        } else {
            alertNotice = AlertNotice(
                title: tr("Could not terminate \(name)", pt: "Não foi possível encerrar \(name)"),
                message: tr(
                    "Process (PID \(pid)) may belong to another user or require administrator privileges.",
                    pt: "O processo (PID \(pid)) pode pertencer a outro usuário ou exigir privilégios administrativos."
                )
            )
        }
    }

    private func performCutSSH() {
        guard !isTogglingSystem else { return }
        isTogglingSystem = true
        let cmd = "P=$(/usr/sbin/lsof -nP -iTCP:22 -sTCP:ESTABLISHED -t 2>/dev/null); "
            + "[ -n \"$P\" ] && /bin/kill -9 $P 2>/dev/null; "
            + "/usr/bin/pkill -x sshd 2>/dev/null; /usr/bin/pkill -x sshd-session 2>/dev/null; /usr/bin/pkill -x sshd-auth 2>/dev/null; "
            + "/bin/launchctl bootout system /System/Library/LaunchDaemons/ssh.plist 2>/dev/null; "
            + "/bin/launchctl disable system/com.openssh.sshd 2>/dev/null; true"

        toggleOverride["ssh"] = false
        toggleAt["ssh"] = Date().timeIntervalSince1970
        Task {
            let (result, stillOpen) = await Task.detached(priority: .userInitiated) {
                (runPrivilegedShell(cmd), isLoopbackPortOpen(22))
            }.value
            isTogglingSystem = false
            bringToFront()
            if isPrivilegedCancel(result.stderr) {
                toggleOverride["ssh"] = nil
                toggleAt["ssh"] = nil
                return
            }
            engine.refreshNow()
            if stillOpen {
                toggleOverride["ssh"] = nil
                toggleAt["ssh"] = nil
                alertNotice = AlertNotice(
                    title: tr("Port 22 still active", pt: "Porta 22 ainda ativa"),
                    message: tr(
                        "Remote Login could not be disabled automatically. Turn it off in System Settings › General › Sharing.",
                        pt: "Não foi possível desativar o Login Remoto automaticamente. Altere em Ajustes do Sistema › Geral › Compartilhamento."
                    ),
                    actionTitle: tr("Open Settings", pt: "Abrir Ajustes"),
                    actionURL: URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension")
                )
            } else {
                alertNotice = AlertNotice(
                    title: tr("SSH access disabled", pt: "Acesso SSH encerrado"),
                    message: tr("Active sessions terminated and port 22 closed.", pt: "Sessões encerradas e porta 22 fechada.")
                )
            }
        }
    }

    private func performClearPanel() {
        let now = Date()
        panelClearedTs = Formatters.timestamp.string(from: now)
        let data = Data(panelClearedTs.utf8)
        _ = writePrivateAtomically(data, to: paths.panelClearedFile, permissions: 0o600)
        ackDate = now
        _ = writePrivateAtomically(data, to: paths.ackTsFile, permissions: 0o600)
        events = []
        refreshDerivedState()
        showToast(tr("Dashboard view cleared", pt: "Vista do painel limpa"), icon: "sparkles", color: .accentColor)
    }

    private func performProtectLogs() {
        guard !isTogglingSystem else { return }
        isTogglingSystem = true
        let jsonl = shellQuote(paths.jsonlFile.path)
        let textLog = shellQuote(paths.logFile.path)
        let dataDir = shellQuote(paths.dataDir.path)
        let uid = getuid()
        let gid = getgid()
        let cmd = """
        [ -L \(dataDir) ] && { echo "symlink bloqueado: \(dataDir)" >&2; exit 1; }
        /bin/mkdir -p \(dataDir) && /usr/sbin/chown \(uid):\(gid) \(dataDir) && /bin/chmod 700 \(dataDir)
        for f in \(jsonl) \(textLog); do
            [ -L "$f" ] && { echo "symlink bloqueado: $f" >&2; exit 1; }
            /usr/bin/touch "$f" && /usr/sbin/chown \(uid):\(gid) "$f" && /bin/chmod 600 "$f" && /usr/bin/chflags sappnd "$f"
        done
        """
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                runPrivilegedShell(cmd)
            }.value
            isTogglingSystem = false
            if result.exitCode != 0 && !isPrivilegedCancel(result.stderr) {
                let msg = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                alertNotice = AlertNotice(
                    title: tr("Could not protect logs", pt: "Não foi possível proteger os logs"),
                    message: msg.isEmpty ? tr("Failed to apply sappnd flag.", pt: "Falha ao aplicar a flag sappnd.") : String(msg.prefix(220))
                )
            } else if result.exitCode == 0 {
                showToast(tr("Append-only (sappnd) protection enabled", pt: "Proteção sappnd aplicada"))
            }
            engine.refreshNow()
            bringToFront()
        }
    }

    func verifyIntegrity() {
        guard !isVerifyingChain else { return }
        isVerifyingChain = true
        let jsonlURL = paths.jsonlFile
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                HashChain.verify(at: jsonlURL, allowLegacyResets: true)
            }.value
            isVerifyingChain = false
            presentIntegrityResult(result)
            bringToFront()
        }
    }

    func presentIntegrityResult(_ result: HashChain.VerificationResult) {
        if result.isValid {
            let resetNote = result.legacyResets > 0
                ? tr(
                    "\n\n(\(result.legacyResets) valid legacy reset(s) prior to chain continuity.)",
                    pt: "\n\n(\(result.legacyResets) reinício(s) legado(s) válidos antes da continuidade de cadeia.)"
                )
                : ""
            let protectionNote = logsProtected
                ? tr("\n\nAppend-only (sappnd) protection active.", pt: "\n\nProteção append-only (sappnd) ativa.")
                : tr("\n\nNote: logs do not have append-only protection yet.", pt: "\n\nAviso: logs ainda sem proteção append-only.")
            alertNotice = AlertNotice(
                title: tr("Integrity verified", pt: "Integridade verificada"),
                message: tr(
                    "\(result.totalRecords) records validated by the SHA-256 chain with no mismatches.\(resetNote)\(protectionNote)",
                    pt: "\(result.totalRecords) registros validados pela cadeia SHA-256 sem divergências.\(resetNote)\(protectionNote)"
                )
            )
        } else if result.brokenLine > 0 {
            alertNotice = AlertNotice(
                title: tr("Hash chain mismatch", pt: "Divergência na cadeia de hash"),
                message: tr(
                    "Verification failed at line \(result.brokenLine) of \(result.totalRecords) records (\(result.error)).",
                    pt: "A verificação falhou na linha \(result.brokenLine) de \(result.totalRecords) registros (\(result.error))."
                )
            )
        } else {
            alertNotice = AlertNotice(
                title: tr("Verification failed", pt: "Falha na verificação"),
                message: result.error.isEmpty ? tr("Could not read sentinel.jsonl.", pt: "Não foi possível ler sentinel.jsonl.") : result.error
            )
        }
    }

    func isTeamTrusted(_ teamID: String) -> Bool {
        let key = teamID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !key.isEmpty, key != "APPLE" else { return false }
        return config.trustedTeams.contains(key)
    }

    func trustTeam(_ teamID: String, label: String) {
        let key = teamID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !key.isEmpty, key != "APPLE" else { return }
        if !config.trustedTeams.contains(key) {
            config.trustedTeams = (config.trustedTeams + [key]).sorted()
            if saveConfig() {
                let display = label.isEmpty ? key : label
                showToast(tr("\(display) added to trusted developers", pt: "\(display) adicionado aos desenvolvedores confiáveis"))
            }
        }
    }

    func untrustTeam(_ teamID: String) {
        let key = teamID.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        config.trustedTeams.removeAll { $0 == key }
        if saveConfig() {
            showToast(tr("Developer removed from trust list", pt: "Desenvolvedor removido da confiança"), icon: "trash", color: .secondary)
        }
    }

    func isPathTrusted(_ path: String) -> Bool {
        let key = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        return config.trustedPaths.contains(key)
    }

    func trustPath(_ path: String) {
        let key = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if !config.trustedPaths.contains(key) {
            config.trustedPaths = (config.trustedPaths + [key]).sorted()
            if saveConfig() {
                let name = URL(fileURLWithPath: key).lastPathComponent
                showToast(tr("\(name) added to trusted binaries", pt: "\(name) adicionado aos binários confiáveis"))
            }
        }
    }

    func untrustPath(_ path: String) {
        let key = path.trimmingCharacters(in: .whitespacesAndNewlines)
        config.trustedPaths.removeAll { $0 == key }
        if saveConfig() {
            showToast(tr("Binary removed from trust list", pt: "Binário removido da confiança"), icon: "trash", color: .secondary)
        }
    }

    func isProcessIgnored(kind: String, proc: String) -> Bool {
        let target = proc.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return false }
        if kind == "tunel" { return parseCommaList(config.ignoredTunnels).contains(target) }
        if kind == "listener" { return parseCommaList(config.ignoredListeners).contains(target) }
        return false
    }

    func ignoreProcessAlways(kind: String, proc: String) {
        let target = proc.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return }
        if kind == "tunel" {
            var list = Set(parseCommaList(config.ignoredTunnels))
            list.insert(target)
            config.ignoredTunnels = list.sorted().joined(separator: ", ")
            if saveConfig() { showToast(tr("\(target) added to allowed list", pt: "\(target) adicionado aos permitidos")) }
        } else if kind == "listener" {
            var list = Set(parseCommaList(config.ignoredListeners))
            list.insert(target)
            config.ignoredListeners = list.sorted().joined(separator: ", ")
            if saveConfig() { showToast(tr("\(target) added to allowed list", pt: "\(target) adicionado aos permitidos")) }
        }
    }

    func canConfirmLegitimate(_ event: Event) -> Bool {
        guard !locked, event.isAlert, event.kind != "ack",
              let digest = event.h, digest.count == 64,
              digest.allSatisfy({ $0.isHexDigit }) else {
            return false
        }
        return !summary.ackedHashes.contains(digest)
    }

    func confirmLegitimate(_ event: Event) {
        guard canConfirmLegitimate(event) else { return }
        let eng = engine
        Task.detached(priority: .userInitiated) {
            _ = eng.appendAck(for: event)
        }
        showToast(tr("Event confirmed in SHA-256 chain", pt: "Evento confirmado na cadeia SHA-256"))
    }

    func hide(_ id: String) {
        hidden.insert(id)
        saveHidden()
        refreshDerivedState()
        showToast(tr("Event hidden", pt: "Evento ocultado"), icon: "eye.slash", color: .secondary)
    }

    func restore(_ id: String) {
        hidden.remove(id)
        saveHidden()
        refreshDerivedState()
        showToast(tr("Event restored", pt: "Evento restaurado"))
    }

    func restoreAllHidden() {
        hidden.removeAll()
        saveHidden()
        refreshDerivedState()
        showToast(tr("All events restored", pt: "Todos os eventos restaurados"))
    }

    func acknowledge() {
        let count = summary.unackedAlertCount
        let now = Date()
        ackDate = now
        _ = writePrivateAtomically(Data(Formatters.timestamp.string(from: now).utf8), to: paths.ackTsFile, permissions: 0o600)
        refreshDerivedState()
        showToast(tr("\(count) alert(s) marked as reviewed", pt: "\(count) alerta(s) marcado(s) como revisado(s)"))
    }

    func pauseToggle() {
        if engineRunning {
            stopEngine()
            showToast(tr("Monitoring paused", pt: "Monitoramento pausado"), icon: "pause.fill", color: .orange)
        } else {
            startEngine()
            showToast(tr("Monitoring enabled", pt: "Monitoramento ativado"), icon: "play.fill", color: .green)
        }
    }

    func restartEngine() {
        stopEngine()
        startEngine()
        showToast(tr("Monitoring restarted", pt: "Monitoramento reiniciado"))
    }

    func openLog() {
        guard FileManager.default.fileExists(atPath: paths.logFile.path) else {
            showToast(tr("Log file does not exist yet", pt: "Arquivo de log ainda não existe"), icon: "doc.text", color: .secondary)
            return
        }
        NSWorkspace.shared.open(paths.logFile)
    }

    func openDataFolder() {
        try? FileManager.default.createDirectory(at: paths.dataDir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(paths.dataDir)
    }

    func revealInFinder(_ path: String) {
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func copyToClipboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(tr("Copied to clipboard", pt: "Copiado para a área de transferência"), icon: "doc.on.doc", color: .accentColor)
    }

    func exportAuditReport(events items: [Event]) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "sentinel-report-\(Formatters.compactStamp.string(from: Date())).txt"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1.0-beta.1"
        let generatedAt = Formatters.timestamp.string(from: Date())
        let jsonlFile = paths.jsonlFile
        let health = postureHealthSummary
        let scheduleLine = config.scheduleEnabled
            ? "\(formatHoursMinutes(config.workStart))–\(formatHoursMinutes(config.workEnd))"
            : tr("Disabled", pt: "Desativada")
        let awayActive = awayMode

        Task.detached(priority: .userInitiated) {
            let chainResult = HashChain.verify(at: jsonlFile, allowLegacyResets: true)
            let chainLine: String
            if chainResult.isValid {
                chainLine = tr("VALID (\(chainResult.totalRecords) records verified)", pt: "VÁLIDA (\(chainResult.totalRecords) registros verificados)")
            } else if chainResult.brokenLine > 0 {
                chainLine = tr("MISMATCH at line \(chainResult.brokenLine) (\(chainResult.error))", pt: "DIVERGÊNCIA na linha \(chainResult.brokenLine) (\(chainResult.error))")
            } else {
                chainLine = tr("UNAVAILABLE (\(chainResult.error))", pt: "INDISPONÍVEL (\(chainResult.error))")
            }
            let postureLine = health.total > 0
                ? tr("\(health.healthy)/\(health.total) healthy controls", pt: "\(health.healthy)/\(health.total) controles saudáveis")
                : tr("Collecting", pt: "Aguardando coleta")

            var lines: [String] = [
                "========================================",
                tr("AUDIT REPORT — SENTINEL v\(version)", pt: "RELATÓRIO DE AUDITORIA — SENTINEL v\(version)"),
                "========================================",
                "\(tr("Generated at", pt: "Gerado em")): \(generatedAt)",
                "\(tr("SHA-256 chain", pt: "Cadeia SHA-256")): \(chainLine)",
                "\(tr("System posture", pt: "Postura do sistema")): \(postureLine)",
                "\(tr("Work schedule", pt: "Janela de expediente")): \(scheduleLine)",
                "\(tr("Away Mode active", pt: "Modo ausente ativo")): \(awayActive ? tr("Yes", pt: "Sim") : tr("No", pt: "Não"))",
                "\(tr("Total exported events", pt: "Total de eventos exportados")): \(items.count)",
                "",
                tr("--- EVENTS ---", pt: "--- EVENTOS ---"),
                "",
            ]
            for event in items {
                let tag = event.isCrit ? tr("CRITICAL", pt: "CRÍTICO") : (event.isAlert ? tr("WARNING", pt: "AVISO") : "INFO")
                let awayTag = event.isAwayEvent ? tr(" [AWAY]", pt: " [AUSÊNCIA]") : ""
                lines.append("[\(event.ts)] [\(tag)]\(awayTag) \(event.humanTitle)")
                lines.append("  \(tr("Detail", pt: "Detalhe")): \(event.cleanSubtitle)")
                lines.append("  \(tr("Raw", pt: "Bruto")):   \(event.msg)")
                if let risk = event.risk {
                    lines.append("  \(tr("Risk", pt: "Risco")):   \(risk)/100")
                }
                if let hash = event.h, !hash.isEmpty {
                    lines.append("  Hash:    \(hash)")
                }
                lines.append("")
            }
            let report = lines.joined(separator: "\n")
            do {
                try report.write(to: url, atomically: true, encoding: .utf8)
                await MainActor.run {
                    self.showToast(tr("Report exported", pt: "Relatório exportado"))
                }
            } catch {
                let errorMsg = error.localizedDescription
                await MainActor.run {
                    self.alertNotice = AlertNotice(title: tr("Failed to export report", pt: "Falha ao exportar relatório"), message: errorMsg)
                }
            }
        }
    }

    func setMainWindowOpener(_ opener: @escaping @MainActor () -> Void) {
        mainWindowOpener = opener
    }

    func bringToFront() {
        NSApp.activate(ignoringOtherApps: true)
        for window in mainWindows {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
    }

    func openMainWindow() {
        mainWindowOpener?()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.applyDockPolicy(isWindowVisible: true)
            self.bringToFront()
            self.updateLiveNetworkTimer()
        }
    }
}
