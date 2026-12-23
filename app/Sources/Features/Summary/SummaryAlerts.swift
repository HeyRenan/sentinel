import SwiftUI

struct SummaryAlerts: View {
    @ObservedObject var store: AppStore
    let selectedEventID: String?
    let onSelect: (Event) -> Void
    @State private var eventToAck: Event? = nil

    var body: some View {
        let alerts = store.summary.recentAlerts
        VStack(alignment: .leading, spacing: DS.Space.sm) {
            SectionHeader(tr("Recent alerts", pt: "Alertas recentes")) {
                if !alerts.isEmpty {
                    Button(tr("See all", pt: "Ver todos")) {
                        store.eventFilter = 1
                        store.selectedPage = .eventos
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            if alerts.isEmpty {
                SurfaceCard {
                    HStack(spacing: DS.Space.sm) {
                        StatusDot(color: .green, size: 7)
                        Text(tr("No recent alerts recorded.", pt: "Nenhum alerta recente registrado."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                DividedCard(items: alerts) { event in
                    AlertSummaryRow(
                        event: event,
                        store: store,
                        isSelected: selectedEventID == event.id,
                        onSelect: { onSelect(event) },
                        onRequestAck: { eventToAck = $0 }
                    )
                }
            }
        }
        .alert(
            tr("Confirm this event as legitimate?", pt: "Confirmar este evento como legítimo?"),
            isPresented: Binding(
                get: { eventToAck != nil },
                set: { if !$0 { eventToAck = nil } }
            ),
            presenting: eventToAck
        ) { event in
            Button(tr("Cancel", pt: "Cancelar"), role: .cancel) {}
            Button(tr("Confirm", pt: "Confirmar")) { store.confirmLegitimate(event) }
        } message: { _ in
            Text(tr(
                "Appends a timestamped confirmation to the SHA-256 chain without modifying the original record.",
                pt: "Adiciona um registro datado de confirmação à cadeia SHA-256 sem modificar o evento original."
            ))
        }
    }
}

private struct AlertSummaryRow: View {
    let event: Event
    @ObservedObject var store: AppStore
    let isSelected: Bool
    let onSelect: () -> Void
    let onRequestAck: (Event) -> Void
    @State private var isHovered = false

    var body: some View {
        let isAcked = event.h.map { store.summary.ackedHashes.contains($0) } ?? false

        Button(action: onSelect) {
            HStack(spacing: DS.Space.md) {
                StatusDot(color: event.severityColor, size: 7)

                VStack(alignment: .leading, spacing: 2) {
                    Text(event.humanTitle)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text(event.cleanSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .frame(minWidth: 0, alignment: .leading)

                Spacer(minLength: DS.Space.sm)

                if isAcked {
                    StatusPill(text: tr("Legitimate", pt: "Legítimo"), color: .green)
                } else if event.isCrit {
                    StatusPill(text: tr("Critical", pt: "Crítico"), color: .red)
                } else if event.isAlert {
                    StatusPill(text: tr("Warning", pt: "Aviso"), color: .orange)
                }

                Text(formatRelativeTime(event.ts))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 52, alignment: .trailing)
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.14)
                            : (isHovered ? Color.primary.opacity(0.04) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button(tr("Hide from dashboard", pt: "Ocultar do painel")) { store.hide(event.id) }
            if store.canConfirmLegitimate(event) {
                Button(tr("Confirm as legitimate", pt: "Confirmar como legítimo")) { onRequestAck(event) }
            }
        }
    }
}
