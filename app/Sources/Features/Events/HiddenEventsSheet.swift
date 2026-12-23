import SwiftUI

struct HiddenEventsSheet: View {
    @ObservedObject var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let items = store.summary.hiddenEvents

        SheetScaffold(
            title: tr("Hidden events", pt: "Eventos ocultos"),
            subtitle: tr("\(items.count) record(s) hidden from view", pt: "\(items.count) registro(s) oculto(s) da visualização"),
            width: 560,
            height: 440
        ) {
            if items.isEmpty {
                EmptyState(icon: "eye", title: tr("No hidden events", pt: "Nenhum evento oculto"))
            } else {
                List(items) { event in
                    HStack(spacing: DS.Space.md) {
                        StatusDot(color: event.severityColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.humanTitle)
                                .font(.callout.weight(.medium))
                            Text("\(event.ts) · \(event.cleanSubtitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Button(tr("Restore", pt: "Restaurar")) {
                            store.restore(event.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
        } footer: {
            if !items.isEmpty {
                Button(tr("Restore all", pt: "Restaurar todos")) {
                    store.restoreAllHidden()
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
            Spacer()
            Button(tr("Close", pt: "Fechar")) { dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.cancelAction)
        }
    }
}
