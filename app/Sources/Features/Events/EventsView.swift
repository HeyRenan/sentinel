import SwiftUI

struct EventsView: View {
    @ObservedObject var store: AppStore
    @State private var searchQuery = ""
    @State private var selectedCategory: EventCategory? = nil
    @State private var selectedEventID: String? = nil
    @State private var inspectorPresented = false
    @State private var eventToAck: Event? = nil
    @State private var showingHiddenSheet = false
    @State private var displayLimit = 200

    private func computeFiltered() -> [Event] {
        let base: [Event]
        switch store.eventFilter {
        case 1:  base = store.summary.visibleEvents.filter(\.isAlert)
        case 2:  base = store.summary.visibleEvents.filter(\.isCrit)
        case 3:  base = store.summary.awayEvents
        default: base = store.summary.visibleEvents
        }
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if selectedCategory == nil && q.isEmpty {
            return base
        }
        return base.filter { event in
            if let selectedCategory, event.category != selectedCategory {
                return false
            }
            if q.isEmpty { return true }
            return event.msg.localizedCaseInsensitiveContains(q)
                || event.humanTitle.localizedCaseInsensitiveContains(q)
                || event.cleanSubtitle.localizedCaseInsensitiveContains(q)
                || event.kind.localizedCaseInsensitiveContains(q)
        }
    }

    private var hasActiveFilter: Bool {
        store.eventFilter != 0 || selectedCategory != nil || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var listSelection: Binding<String?> {
        Binding(
            get: { selectedEventID },
            set: { newValue in
                selectedEventID = newValue
                if newValue != nil && !inspectorPresented {
                    inspectorPresented = true
                }
            }
        )
    }

    var body: some View {
        let items = computeFiltered()
        let visibleItems = Array(items.prefix(displayLimit))
        let alertCount = store.summary.visibleEvents.filter(\.isAlert).count
        let critCount = store.summary.visibleEvents.filter(\.isCrit).count
        let awayCount = store.summary.awayEvents.count
        let selectedEvent = selectedEventID.flatMap { id in
            items.first(where: { $0.id == id }) ?? store.summary.allEvents.first(where: { $0.id == id })
        }

        TrailingInspectorLayout(isPresented: inspectorPresented) {
            VStack(spacing: 0) {
                ViewControlBar {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.sm) {
                            FilterChip(title: tr("All", pt: "Todos"), isSelected: store.eventFilter == 0) { store.eventFilter = 0 }
                            FilterChip(title: alertCount > 0 ? tr("Alerts (\(alertCount))", pt: "Alertas (\(alertCount))") : tr("Alerts", pt: "Alertas"), isSelected: store.eventFilter == 1) { store.eventFilter = 1 }
                            FilterChip(title: critCount > 0 ? tr("Critical (\(critCount))", pt: "Críticos (\(critCount))") : tr("Critical", pt: "Críticos"), isSelected: store.eventFilter == 2) { store.eventFilter = 2 }
                            FilterChip(title: awayCount > 0 ? tr("Away (\(awayCount))", pt: "Ausência (\(awayCount))") : tr("Away", pt: "Ausência"), isSelected: store.eventFilter == 3) { store.eventFilter = 3 }

                            Divider().frame(height: 18).padding(.horizontal, 2)

                            Menu {
                                Button(tr("All categories", pt: "Todas as categorias")) { selectedCategory = nil }
                                Divider()
                                ForEach(EventCategory.allCases) { category in
                                    Button {
                                        selectedCategory = category
                                    } label: {
                                        Label(category.displayName, systemImage: category.icon)
                                    }
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: selectedCategory?.icon ?? "line.3.horizontal.decrease")
                                        .font(.caption)
                                    Text(selectedCategory?.displayName ?? tr("Category", pt: "Categoria"))
                                        .font(.callout)
                                }
                                .foregroundStyle(selectedCategory == nil ? Color.primary.opacity(0.85) : Color.accentColor)
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    InlineSearchField(text: $searchQuery, prompt: tr("Search event, process, or IP...", pt: "Buscar evento, processo ou IP..."), width: 200)

                    ViewThatFits(in: .horizontal) {
                        Text(tr("\(items.count) record(s)", pt: "\(items.count) registro(s)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Text("\(items.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }

                    if !store.summary.hiddenEvents.isEmpty {
                        Button(tr("Hidden (\(store.summary.hiddenEvents.count))", pt: "Ocultos (\(store.summary.hiddenEvents.count))")) {
                            showingHiddenSheet = true
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .fixedSize()
                    }

                    Button {
                        store.exportAuditReport(events: items)
                    } label: {
                        Image(systemName: "square.and.arrow.up")
                            .font(.callout)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .disabled(items.isEmpty)
                    .help(tr("Export audit report (.txt)", pt: "Exportar relatório de auditoria (.txt)"))

                    Button {
                        inspectorPresented.toggle()
                    } label: {
                        Image(systemName: "sidebar.trailing")
                            .font(.callout)
                            .foregroundStyle(inspectorPresented ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help(tr("Show or hide details inspector", pt: "Mostrar ou ocultar painel de detalhes"))
                }
                Divider()

                if visibleItems.isEmpty {
                    EmptyState(
                        icon: hasActiveFilter ? "line.3.horizontal.decrease.circle" : "tray",
                        title: tr("No events found", pt: "Nenhum evento encontrado"),
                        detail: hasActiveFilter
                            ? tr("No records match the current filter or search.", pt: "Nenhum registro corresponde ao filtro ou busca atual.")
                            : tr("Security events will appear here automatically.", pt: "Os eventos de segurança aparecerão aqui automaticamente."),
                        actionTitle: hasActiveFilter ? tr("Clear filters", pt: "Limpar filtros") : nil,
                        action: hasActiveFilter ? {
                            store.eventFilter = 0
                            selectedCategory = nil
                            searchQuery = ""
                        } : nil
                    )
                } else {
                    List(visibleItems, selection: listSelection) { event in
                        eventListRow(event)
                            .tag(event.id)
                            .contextMenu {
                                Button(tr("Hide from dashboard", pt: "Ocultar do painel")) {
                                    store.hide(event.id)
                                }
                                if store.canConfirmLegitimate(event) {
                                    Button(tr("Confirm as legitimate", pt: "Confirmar como legítimo")) {
                                        eventToAck = event
                                    }
                                }
                                Divider()
                                Button(tr("Copy record", pt: "Copiar registro")) {
                                    store.copyToClipboard("[\(event.ts)] \(event.humanTitle) — \(event.msg)")
                                }
                            }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))

                    if items.count > displayLimit {
                        Divider()
                        HStack {
                            Spacer()
                            Button(tr("Show more (\(items.count - displayLimit) remaining)", pt: "Mostrar mais (\(items.count - displayLimit) restantes)")) {
                                displayLimit += 200
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Spacer()
                        }
                        .padding(.vertical, DS.Space.sm)
                        .background(Color(nsColor: .windowBackgroundColor))
                    }
                }
            }
        } inspector: {
            EventInspectorView(
                event: selectedEvent,
                store: store,
                onClose: {
                    inspectorPresented = false
                    selectedEventID = nil
                }
            )
        }
        .onAppear {
            if let incoming = store.selectedEventID {
                selectedEventID = incoming
                inspectorPresented = true
                store.selectedEventID = nil
            }
        }
        .onChange(of: store.selectedEventID) { _, incoming in
            if let incoming {
                selectedEventID = incoming
                inspectorPresented = true
                store.selectedEventID = nil
            }
        }
        .onChange(of: store.eventFilter) { _, _ in displayLimit = 200 }
        .onChange(of: selectedCategory) { _, _ in displayLimit = 200 }
        .onChange(of: searchQuery) { _, _ in displayLimit = 200 }
        .sheet(isPresented: $showingHiddenSheet) {
            HiddenEventsSheet(store: store)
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

    private func eventListRow(_ event: Event) -> some View {
        let isAcked = event.h.map { store.summary.ackedHashes.contains($0) } ?? false
        let dayPart = formatShortDay(String(event.ts.prefix(10)))
        let timePart = String(formatTimePart(event.ts).prefix(5))

        return HStack(alignment: .center, spacing: DS.Space.md) {
            StatusDot(color: event.severityColor, size: 8)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: DS.Space.sm) {
                    Text(event.humanTitle)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(minWidth: 0, alignment: .leading)
                    Spacer(minLength: DS.Space.sm)
                    Text("\(dayPart) · \(timePart)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }

                HStack(spacing: DS.Space.sm) {
                    Text("\(event.categoryName) · \(event.cleanSubtitle)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(minWidth: 0, alignment: .leading)

                    Spacer(minLength: DS.Space.sm)

                    if isAcked {
                        StatusPill(text: tr("Legitimate", pt: "Legítimo"), color: .green)
                    } else if event.isCrit {
                        StatusPill(text: tr("Critical", pt: "Crítico"), color: .red)
                    } else if event.isAlert {
                        StatusPill(text: tr("Warning", pt: "Aviso"), color: .orange)
                    }
                    if event.isAwayEvent {
                        StatusPill(text: tr("Away", pt: "Ausência"), color: .orange)
                    }
                }
            }
        }
        .opacity(event.isAlert || event.isCrit || isAcked ? 1.0 : 0.78)
        .padding(.vertical, 5)
    }
}
