import AppKit
import SwiftUI

/// Lightweight trailing panel that avoids macOS NSSplitViewController `.inspector` animation jank.
struct TrailingInspectorLayout<Main: View, Inspector: View>: View {
    let isPresented: Bool
    var width: CGFloat = 330
    @ViewBuilder var main: () -> Main
    @ViewBuilder var inspector: () -> Inspector

    var body: some View {
        HStack(spacing: 0) {
            main()
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)

            if isPresented {
                Divider()
                inspector()
                    .frame(width: width)
                    .frame(maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct TrustRuleAction {
    let label: String
    let help: String
    let isTrusted: Bool
    let apply: () -> Void
}

struct IgnoreProcessAction {
    let process: String
    let isIgnored: Bool
    let apply: () -> Void
}

struct InspectorContentView: View {
    private static let panelWidth: CGFloat = 330

    let title: String
    let subtitle: String
    let accent: Color
    let badge: String
    let rows: [DetailField]
    var guidance: String? = nil
    var riskScore: Int? = nil
    var riskReasons: [String] = []
    var evidence: URL? = nil
    var ackState: AckState = .unavailable
    var onAck: (() -> Void)? = nil
    var trustAction: TrustRuleAction? = nil
    var ignoreAction: IgnoreProcessAction? = nil
    var revealPath: String? = nil
    var onReveal: (() -> Void)? = nil
    var killLabel: String? = nil
    var onKill: (() -> Void)? = nil
    var onCopy: ((String) -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @State private var confirmingAck = false
    @State private var copied = false
    @State private var copyTask: Task<Void, Never>? = nil

    private var copyableSummary: String {
        let header = "[\(badge)] \(title) — \(subtitle)"
        let body = rows.map { "\($0.label): \($0.value)" }.joined(separator: "\n")
        return "\(header)\n\(body)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: DS.Space.sm) {
                VStack(alignment: .leading, spacing: DS.Space.xs) {
                    StatusPill(text: badge, color: accent)
                    Text(title)
                        .font(.headline)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 22, height: 22)
                            .background(Color.primary.opacity(0.05), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                    .help(tr("Close inspector", pt: "Fechar inspetor"))
                }
            }
            .padding(DS.Space.lg)

            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    if let riskScore {
                        let riskColor: Color = riskScore >= RiskThreshold.critical ? .red : (riskScore >= RiskThreshold.warning ? .orange : .secondary)
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            SectionHeader(tr("Risk analysis", pt: "Análise de risco")) {
                                StatusPill(text: "\(riskScore)/100", color: riskColor)
                            }
                            if !riskReasons.isEmpty {
                                SurfaceCard(tone: riskScore >= RiskThreshold.warning ? riskColor : nil, padding: DS.Space.md) {
                                    VStack(alignment: .leading, spacing: 5) {
                                        ForEach(riskReasons, id: \.self) { reason in
                                            HStack(alignment: .top, spacing: 6) {
                                                Text("•")
                                                    .font(.caption.weight(.semibold))
                                                    .foregroundStyle(riskColor)
                                                Text(reason)
                                                    .font(.caption)
                                                    .multilineTextAlignment(.leading)
                                                    .fixedSize(horizontal: false, vertical: true)
                                                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    if let guidance, !guidance.isEmpty {
                        SurfaceCard(tone: accent == .secondary ? nil : accent, padding: DS.Space.md) {
                            Text(guidance)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    VStack(alignment: .leading, spacing: DS.Space.sm) {
                        SectionHeader(tr("Details", pt: "Detalhes")) {
                            Button {
                                if let onCopy {
                                    onCopy(copyableSummary)
                                } else {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(copyableSummary, forType: .string)
                                }
                                copied = true
                                copyTask?.cancel()
                                copyTask = Task {
                                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                                    guard !Task.isCancelled else { return }
                                    copied = false
                                }
                            } label: {
                                Label(copied ? tr("Copied", pt: "Copiado") : tr("Copy", pt: "Copiar"), systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }

                        SurfaceCard(padding: DS.Space.md) {
                            VStack(alignment: .leading, spacing: DS.Space.sm) {
                                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(row.label)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                        Text(row.value)
                                            .font(.system(.caption, design: .monospaced))
                                            .foregroundStyle(.primary)
                                            .multilineTextAlignment(.leading)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                    }
                                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                    if index < rows.count - 1 {
                                        Divider().opacity(0.4)
                                    }
                                }
                            }
                            .textSelection(.enabled)
                        }
                    }

                    if hasActions {
                        VStack(alignment: .leading, spacing: DS.Space.sm) {
                            SectionHeader(tr("Actions", pt: "Ações"))

                            if let evidence {
                                inspectorActionButton(
                                    title: tr("Open forensic snapshot", pt: "Abrir evidência forense"),
                                    icon: "doc.text.magnifyingglass"
                                ) {
                                    NSWorkspace.shared.open(evidence)
                                }
                            }

                            switch ackState {
                            case .unavailable:
                                EmptyView()
                            case .available:
                                inspectorActionButton(
                                    title: tr("Confirm as legitimate", pt: "Confirmar como legítimo"),
                                    icon: "checkmark.seal",
                                    prominent: true
                                ) {
                                    confirmingAck = true
                                }
                            case .confirmed:
                                inspectorStatusRow(
                                    text: tr("Confirmed in SHA-256 chain", pt: "Confirmado na cadeia SHA-256"),
                                    icon: "checkmark.seal.fill",
                                    color: .green
                                )
                            }

                            if let trustAction {
                                if trustAction.isTrusted {
                                    inspectorStatusRow(
                                        text: tr("Trusted (\(trustAction.label))", pt: "Confiável (\(trustAction.label))"),
                                        icon: "checkmark.shield.fill",
                                        color: .green
                                    )
                                } else {
                                    inspectorActionButton(
                                        title: tr("Trust \(trustAction.label)", pt: "Confiar em \(trustAction.label)"),
                                        icon: "checkmark.shield",
                                        help: trustAction.help,
                                        action: trustAction.apply
                                    )
                                }
                            } else if let ignoreAction {
                                if ignoreAction.isIgnored {
                                    inspectorStatusRow(
                                        text: tr("Allowed (\(ignoreAction.process))", pt: "Permitido (\(ignoreAction.process))"),
                                        icon: "checkmark.circle",
                                        color: .secondary
                                    )
                                } else {
                                    inspectorActionButton(
                                        title: tr("Always ignore (\(ignoreAction.process))", pt: "Ignorar sempre (\(ignoreAction.process))"),
                                        icon: "hand.raised.slash",
                                        action: ignoreAction.apply
                                    )
                                }
                            }

                            if let revealPath, !revealPath.isEmpty, let onReveal {
                                inspectorActionButton(
                                    title: tr("Reveal binary in Finder", pt: "Revelar binário no Finder"),
                                    icon: "folder",
                                    action: onReveal
                                )
                            }

                            if let killLabel, !killLabel.isEmpty, let onKill {
                                inspectorActionButton(
                                    title: killLabel,
                                    icon: "xmark.octagon",
                                    destructive: true,
                                    action: onKill
                                )
                            }
                        }
                    }
                }
                .frame(width: max(220, Self.panelWidth - DS.Space.lg * 2), alignment: .leading)
                .padding(DS.Space.lg)
            }
        }
        .frame(width: Self.panelWidth)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .onDisappear { copyTask?.cancel() }
        .alert(tr("Confirm this event as legitimate?", pt: "Confirmar este evento como legítimo?"), isPresented: $confirmingAck) {
            Button(tr("Cancel", pt: "Cancelar"), role: .cancel) {}
            Button(tr("Confirm", pt: "Confirmar")) { onAck?() }
        } message: {
            Text(tr(
                "Appends a timestamped confirmation to the SHA-256 chain without modifying the original record.",
                pt: "Adiciona um registro datado de confirmação à cadeia SHA-256 sem modificar o evento original."
            ))
        }
    }

    @ViewBuilder
    private func inspectorActionButton(
        title: String,
        icon: String,
        prominent: Bool = false,
        destructive: Bool = false,
        help: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        let label = HStack(spacing: 6) {
            Image(systemName: icon)
            Text(title)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(minWidth: 0, maxWidth: .infinity)

        if prominent {
            Button(action: action) { label }
                .buttonStyle(.borderedProminent)
                .help(help ?? title)
        } else if destructive {
            Button(role: .destructive, action: action) { label }
                .buttonStyle(.bordered)
                .help(help ?? title)
        } else {
            Button(action: action) { label }
                .buttonStyle(.bordered)
                .help(help ?? title)
        }
    }

    private func inspectorStatusRow(text: String, icon: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
            Text(text)
                .font(.caption)
                .foregroundStyle(color)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    private var hasActions: Bool {
        evidence != nil
            || ackState != .unavailable
            || trustAction != nil
            || ignoreAction != nil
            || (revealPath?.isEmpty == false)
            || (killLabel?.isEmpty == false)
    }
}

struct EventInspectorView: View {
    let event: Event?
    @ObservedObject var store: AppStore
    var onClose: (() -> Void)? = nil

    var body: some View {
        if let event {
            makeEventInspector(event, store: store, onClose: onClose)
        } else {
            EmptyState(
                icon: "sidebar.trailing",
                title: tr("No item selected", pt: "Nenhum item selecionado"),
                detail: tr(
                    "Select an event to inspect metadata, SHA-256 hash, and actions.",
                    pt: "Selecione um evento para inspecionar metadados, hash SHA-256 e ações."
                )
            )
            .padding(.horizontal, DS.Space.md)
        }
    }
}

@MainActor
private func makeTrustRuleAction(
    tier: String,
    teamID: String,
    signer: String,
    path: String,
    store: AppStore
) -> TrustRuleAction? {
    if tier == "developer", !teamID.isEmpty, teamID != "APPLE" {
        let label = signer.isEmpty ? teamID : signer
        return TrustRuleAction(
            label: label,
            help: tr("Trust developer \(label) (\(teamID))", pt: "Confiar no desenvolvedor \(label) (\(teamID))"),
            isTrusted: store.isTeamTrusted(teamID),
            apply: { store.trustTeam(teamID, label: label) }
        )
    }
    if !path.isEmpty, tier != "apple" {
        let binName = URL(fileURLWithPath: path).lastPathComponent
        return TrustRuleAction(
            label: binName,
            help: tr("Trust binary \(path)", pt: "Confiar no binário \(path)"),
            isTrusted: store.isPathTrusted(path),
            apply: { store.trustPath(path) }
        )
    }
    return nil
}

@MainActor
func makeEventInspector(_ event: Event, store: AppStore, onClose: (() -> Void)? = nil) -> InspectorContentView {
    var rows = [
        DetailField(label: tr("Timestamp", pt: "Quando"), value: event.ts),
        DetailField(label: tr("Type", pt: "Tipo"), value: event.kind),
    ]
    if let trustLabel = event.data?["trust_label"], !trustLabel.isEmpty {
        rows.append(DetailField(label: tr("Signature", pt: "Assinatura"), value: trustLabel))
    }
    if let exe = event.data?["exe_path"], !exe.isEmpty {
        rows.append(DetailField(label: tr("Binary", pt: "Binário"), value: exe))
    }
    if let team = event.data?["team_id"], !team.isEmpty, team != "APPLE" {
        rows.append(DetailField(label: "Team ID", value: team))
    }
    rows.append(DetailField(label: tr("Raw record", pt: "Registro bruto"), value: event.msg))
    let hiddenKeys: Set<String> = ["subtype", "trust", "trust_label", "exe_path", "team_id", "signer"]
    for (key, value) in (event.data ?? [:]).sorted(by: { $0.key < $1.key }) where !hiddenKeys.contains(key) {
        rows.append(DetailField(label: key.capitalized, value: value))
    }
    if let h = event.h, !h.isEmpty {
        rows.append(DetailField(label: tr("SHA-256 hash", pt: "Hash SHA-256"), value: h))
    }

    let digest = event.h ?? ""
    let ackState: AckState
    if !digest.isEmpty && store.summary.ackedHashes.contains(digest) {
        ackState = .confirmed
    } else if store.canConfirmLegitimate(event) {
        ackState = .available
    } else {
        ackState = .unavailable
    }

    let exePath = event.data?["exe_path"] ?? ""
    let trustAction = makeTrustRuleAction(
        tier: event.data?["trust"] ?? "",
        teamID: event.data?["team_id"] ?? "",
        signer: event.data?["signer"] ?? "",
        path: exePath,
        store: store
    )
    let ignoreAction = ignorableProcess(for: event).map { proc in
        IgnoreProcessAction(
            process: proc,
            isIgnored: store.isProcessIgnored(kind: event.kind, proc: proc),
            apply: { store.ignoreProcessAlways(kind: event.kind, proc: proc) }
        )
    }

    return InspectorContentView(
        title: event.humanTitle,
        subtitle: "\(formatRelativeTime(event.ts)) · \(event.ts)",
        accent: event.severityColor,
        badge: event.severityLabel,
        rows: rows,
        guidance: event.effectiveGuidance,
        riskScore: event.risk,
        riskReasons: event.reasons ?? [],
        evidence: store.evidenceFile(for: event),
        ackState: ackState,
        onAck: ackState == .available ? { store.confirmLegitimate(event) } : nil,
        trustAction: trustAction,
        ignoreAction: ignoreAction,
        revealPath: exePath.isEmpty ? nil : exePath,
        onReveal: exePath.isEmpty ? nil : { store.revealInFinder(exePath) },
        onCopy: { store.copyToClipboard($0) },
        onClose: onClose
    )
}

@MainActor
func makeConnectionInspector(_ conn: LiveNetworkConnection, store: AppStore, onClose: (() -> Void)? = nil) -> InspectorContentView {
    var rows = [
        DetailField(label: tr("Process", pt: "Processo"), value: "\(conn.proc) (PID \(String(conn.pid)))"),
        DetailField(label: tr("User", pt: "Usuário"), value: conn.user),
        DetailField(label: tr("Direction", pt: "Direção"), value: conn.direction.displayName),
        DetailField(label: tr("Service", pt: "Serviço"), value: conn.serviceName),
        DetailField(label: tr("Local", pt: "Local"), value: conn.localEndpoint),
    ]
    if !conn.remoteEndpoint.isEmpty {
        rows.append(DetailField(label: tr("Remote", pt: "Remoto"), value: conn.remoteEndpoint))
    }
    rows.append(DetailField(label: tr("Signature", pt: "Assinatura"), value: conn.trust.label))
    if !conn.trust.teamID.isEmpty && conn.trust.teamID != "APPLE" {
        rows.append(DetailField(label: "Team ID", value: conn.trust.teamID))
    }
    if !conn.trust.path.isEmpty {
        rows.append(DetailField(label: tr("Binary", pt: "Binário"), value: conn.trust.path))
    }

    let accent: Color
    switch conn.trust.tier {
    case .apple:              accent = .secondary
    case .developer:          accent = .accentColor
    case .adhoc, .unknown:    accent = .orange
    case .unsigned, .invalid: accent = .red
    }

    let trustAction = makeTrustRuleAction(
        tier: conn.trust.tier.rawValue,
        teamID: conn.trust.teamID,
        signer: conn.trust.signer,
        path: conn.trust.path,
        store: store
    )
    let canKill = conn.pid > 1 && conn.pid != getpid()
    let subtitle = conn.remoteEndpoint.isEmpty
        ? tr("Listening on \(conn.localEndpoint)", pt: "Escutando em \(conn.localEndpoint)")
        : "\(conn.localEndpoint) → \(conn.remoteEndpoint)"

    return InspectorContentView(
        title: conn.proc,
        subtitle: subtitle,
        accent: accent,
        badge: conn.trust.label,
        rows: rows,
        trustAction: trustAction,
        revealPath: conn.trust.path.isEmpty ? nil : conn.trust.path,
        onReveal: conn.trust.path.isEmpty ? nil : { store.revealInFinder(conn.trust.path) },
        killLabel: canKill ? tr("Terminate process (\(conn.proc))", pt: "Encerrar processo (\(conn.proc))") : nil,
        onKill: canKill ? { store.requestKillProcess(pid: conn.pid, name: conn.proc) } : nil,
        onCopy: { store.copyToClipboard($0) },
        onClose: onClose
    )
}
