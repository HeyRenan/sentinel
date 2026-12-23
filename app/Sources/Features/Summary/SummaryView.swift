import SwiftUI

struct SummaryView: View {
    @ObservedObject var store: AppStore
    @State private var selectedEvent: Event? = nil
    @State private var inspectorPresented = false

    private var hasStatusIssue: Bool {
        !store.engineRunning || store.summary.hasUnackedCritical || store.summary.hasUnackedWarning
    }

    var body: some View {
        TrailingInspectorLayout(isPresented: inspectorPresented) {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.xl) {
                    heroHeader
                    metricsRow
                    postureSection
                    sessionsSection
                    SummaryAlerts(
                        store: store,
                        selectedEventID: inspectorPresented ? selectedEvent?.id : nil,
                        onSelect: { event in
                            selectedEvent = event
                            inspectorPresented = true
                        }
                    )
                }
                .padding(DS.Space.lg)
            }
        } inspector: {
            EventInspectorView(
                event: selectedEvent,
                store: store,
                onClose: {
                    inspectorPresented = false
                    selectedEvent = nil
                }
            )
        }
    }

    private var heroHeader: some View {
        SurfaceCard(tone: hasStatusIssue ? store.statusColor : (store.awayMode ? .orange : nil), padding: DS.Space.lg) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Space.md + 2) {
                    heroInfo
                    Spacer(minLength: DS.Space.sm)
                    heroActions
                }

                VStack(alignment: .leading, spacing: DS.Space.md) {
                    heroInfo
                    heroActions
                }
            }
        }
    }

    private var scheduleBadge: (text: String, color: Color) {
        if store.awayMode {
            return (tr("Away mode active", pt: "Modo ausente ativo"), .orange)
        }
        if !store.config.scheduleEnabled {
            return (tr("Manual away mode", pt: "Modo ausente manual"), .secondary)
        }
        if store.isOutsideWorkHoursNow {
            return (tr("Off-hours · Guard armed", pt: "Fora do expediente · Vigilância ativa"), .orange)
        }
        let window = "\(formatHoursMinutes(store.config.workStart))–\(formatHoursMinutes(store.config.workEnd))"
        return (tr("Work hours \(window)", pt: "Expediente \(window)"), .secondary)
    }

    private var heroInfo: some View {
        let badge = scheduleBadge
        return HStack(alignment: .top, spacing: DS.Space.md + 2) {
            Image(systemName: store.icon)
                .font(.system(size: 28, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(store.statusColor)
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: DS.Space.sm) {
                    Text(store.statusWord)
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    StatusPill(text: badge.text, color: badge.color)
                }
                Text(
                    store.logsProtected
                        ? tr("SHA-256 chain active · append-only protection enabled", pt: "Cadeia SHA-256 ativa · proteção append-only habilitada")
                        : tr("SHA-256 chain active · real-time away guard and persistence monitoring", pt: "Cadeia SHA-256 ativa · monitoramento de ausência e persistência em tempo real")
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    private var heroActions: some View {
        HStack(spacing: DS.Space.sm) {
            Button {
                store.toggleAwayMode()
            } label: {
                Label(
                    store.awayMode ? tr("I'm back", pt: "Voltei") : tr("Away mode", pt: "Modo ausente"),
                    systemImage: store.awayMode ? "sun.max.fill" : "moon.stars.fill"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(store.awayMode ? .orange : .accentColor)
            .fixedSize()

            verifyChainButton
        }
    }

    private var verifyChainButton: some View {
        Button {
            store.verifyIntegrity()
        } label: {
            if store.isVerifyingChain {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(tr("Verifying...", pt: "Verificando..."))
                }
            } else {
                Label(tr("Verify chain", pt: "Verificar cadeia"), systemImage: "checkmark.shield")
            }
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .disabled(store.isVerifyingChain)
    }

    private var metricsRow: some View {
        let health = store.postureHealthSummary
        let postureIssues = max(0, health.total - health.healthy)

        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 195), spacing: DS.Space.md)], spacing: DS.Space.md) {
            Button {
                store.eventFilter = 1
                store.selectedPage = .eventos
            } label: {
                MetricTile(
                    icon: "bell",
                    title: tr("Pending alerts", pt: "Alertas pendentes"),
                    value: "\(store.summary.unackedAlertCount)",
                    detail: store.summary.hasUnackedCritical ? tr("Contains critical", pt: "Contém crítico") : tr("Review up to date", pt: "Revisão em dia"),
                    alertTint: store.summary.hasUnackedCritical ? .red : (store.summary.unackedAlertCount > 0 ? .orange : nil)
                )
            }
            .buttonStyle(.plain)

            Button {
                store.eventFilter = 3
                store.selectedPage = .eventos
            } label: {
                MetricTile(
                    icon: "moon.stars",
                    title: tr("Off-hours events", pt: "Acessos fora de hora"),
                    value: "\(store.summary.awayEvents.count)",
                    detail: store.summary.awayEvents.first.map { tr("Latest \(formatRelativeTime($0.ts))", pt: "Último \(formatRelativeTime($0.ts))") } ?? tr("None recorded", pt: "Nenhum registrado"),
                    alertTint: store.summary.awayEvents.isEmpty ? nil : .orange
                )
            }
            .buttonStyle(.plain)

            Button {
                store.forceReload(notify: true)
            } label: {
                MetricTile(
                    icon: "shield.checkered",
                    title: tr("System posture", pt: "Postura do sistema"),
                    value: health.total > 0 ? "\(health.healthy)/\(health.total)" : "—",
                    detail: postureIssues == 0 ? tr("All controls healthy", pt: "Todos os controles saudáveis") : tr("\(postureIssues) item(s) to review", pt: "\(postureIssues) ponto(s) de atenção"),
                    alertTint: postureIssues > 0 ? .orange : nil
                )
            }
            .buttonStyle(.plain)

            Button {
                store.selectedPage = .rede
            } label: {
                MetricTile(
                    icon: "network",
                    title: tr("Listening services", pt: "Serviços em escuta"),
                    value: "\(store.listenerCount)",
                    detail: tr("Inspect connections by process", pt: "Inspecionar conexões por processo")
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func isCardInteractive(_ card: PostureCard) -> Bool {
        (card.toggleKey != nil && card.isRisk) || card.page != nil
    }

    private func isCardDisabled(_ card: PostureCard) -> Bool {
        guard let key = card.toggleKey else { return false }
        if key == "engine" { return false }
        return store.isTogglingSystem
    }

    private func postureCardContent(_ card: PostureCard, interactive: Bool) -> some View {
        SurfaceCard(tone: card.isRisk ? card.color : nil, padding: DS.Space.md, hoverable: interactive) {
            HStack(spacing: DS.Space.md) {
                Image(systemName: card.icon)
                    .font(.body)
                    .foregroundStyle(card.isRisk ? card.color : Color.secondary)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        StatusDot(color: card.isRisk ? card.color : (card.color == .secondary ? .secondary : .green), size: 6)
                        Text(card.value)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(card.isRisk ? card.color : Color.primary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if interactive {
                    if let key = card.toggleKey, card.isRisk {
                        Text(key == "engine" ? tr("Enable", pt: "Ativar") : (card.toggleOn ? tr("Disable", pt: "Desativar") : tr("Enable", pt: "Ativar")))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(card.color)
                            .fixedSize()
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var postureSection: some View {
        let riskCount = store.postureCards.filter(\.isRisk).count
        return VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(
                tr("System posture", pt: "Postura do sistema"),
                detail: riskCount == 0 ? tr("All controls healthy", pt: "Todos os controles saudáveis") : tr("\(riskCount) item(s) to review", pt: "\(riskCount) ponto(s) de atenção")
            )
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: DS.Space.md)], spacing: DS.Space.md) {
                ForEach(store.postureCards) { card in
                    let interactive = isCardInteractive(card)
                    if interactive {
                        Button {
                            handleCardTap(card)
                        } label: {
                            postureCardContent(card, interactive: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(isCardDisabled(card))
                    } else {
                        postureCardContent(card, interactive: false)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var sessionsSection: some View {
        if !store.activeSessions.isEmpty {
            VStack(alignment: .leading, spacing: DS.Space.sm) {
                SectionHeader(tr("Active remote sessions", pt: "Sessões remotas ativas"), detail: "\(store.activeSessions.count)")
                DividedCard(items: store.activeSessions) { session in
                    HStack(spacing: DS.Space.sm) {
                        StatusDot(color: .orange, size: 7)
                        Text(session.user)
                            .font(.callout.weight(.medium))
                        Text(session.tty)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(session.origin)
                            .font(.caption.monospaced())
                            .foregroundStyle(.orange)
                    }
                    .padding(.horizontal, DS.Space.sm)
                    .padding(.vertical, 6)
                }
            }
        }
    }

    private func handleCardTap(_ card: PostureCard) {
        if card.toggleKey == "engine" {
            store.pauseToggle()
        } else if let toggleKey = card.toggleKey, card.isRisk {
            store.setToggle(toggleKey, on: !card.toggleOn)
        } else if let page = card.page {
            store.selectedPage = page
        }
    }
}
