import SwiftUI

struct NetworkView: View {
    @ObservedObject var store: AppStore
    @State private var directionFilter: NetworkDirection? = nil
    @State private var searchQuery = ""
    @State private var selectedID: String? = nil
    @State private var inspectorPresented = false

    private func computeFiltered() -> [LiveNetworkConnection] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.liveConnections.filter { conn in
            if let directionFilter, conn.direction != directionFilter {
                return false
            }
            if q.isEmpty { return true }
            return conn.proc.localizedCaseInsensitiveContains(q)
                || conn.localEndpoint.localizedCaseInsensitiveContains(q)
                || conn.remoteEndpoint.localizedCaseInsensitiveContains(q)
                || conn.serviceName.localizedCaseInsensitiveContains(q)
                || conn.trust.label.localizedCaseInsensitiveContains(q)
                || String(conn.pid).contains(q)
        }
    }

    private var hasActiveFilter: Bool {
        directionFilter != nil || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var listSelection: Binding<String?> {
        Binding(
            get: { selectedID },
            set: { newValue in
                selectedID = newValue
                if newValue != nil && !inspectorPresented {
                    inspectorPresented = true
                }
            }
        )
    }

    var body: some View {
        let items = computeFiltered()
        let selectedConn = selectedID.flatMap { id in store.liveConnections.first(where: { $0.id == id }) }

        TrailingInspectorLayout(isPresented: inspectorPresented) {
            VStack(spacing: 0) {
                ViewControlBar {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: DS.Space.sm) {
                            FilterChip(title: tr("All", pt: "Todos"), isSelected: directionFilter == nil) { directionFilter = nil }
                            ForEach(NetworkDirection.allCases) { dir in
                                FilterChip(title: dir.displayName, isSelected: directionFilter == dir) {
                                    directionFilter = dir
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    InlineSearchField(text: $searchQuery, prompt: tr("Search process, IP, or port...", pt: "Buscar processo, IP ou porta..."), width: 200)

                    ViewThatFits(in: .horizontal) {
                        Text(tr("\(items.count) connection(s)", pt: "\(items.count) conexão(ões)"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Text("\(items.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize()
                    }

                    Button {
                        store.refreshLiveNetwork(showSpinner: true)
                    } label: {
                        if store.isLoadingNetwork {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.callout)
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .fixedSize()
                    .help(tr("Refresh connections now", pt: "Atualizar conexões agora"))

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

                if items.isEmpty {
                    EmptyState(
                        icon: hasActiveFilter ? "line.3.horizontal.decrease.circle" : "network",
                        title: tr("No active connections", pt: "Nenhuma conexão ativa"),
                        detail: hasActiveFilter
                            ? tr("No connections match the current filter or search.", pt: "Nenhuma conexão corresponde ao filtro ou busca atual.")
                            : tr(
                                "TCP connections and listening services appear here in real time with no root daemon required.",
                                pt: "Conexões TCP e serviços em escuta aparecem aqui em tempo real sem necessidade de privilégios root."
                            ),
                        actionTitle: hasActiveFilter ? tr("Clear filters", pt: "Limpar filtros") : nil,
                        action: hasActiveFilter ? {
                            directionFilter = nil
                            searchQuery = ""
                        } : nil
                    )
                } else {
                    List(items, selection: listSelection) { conn in
                        connectionRow(conn)
                            .tag(conn.id)
                            .contextMenu {
                                if !conn.trust.path.isEmpty {
                                    Button(tr("Reveal binary in Finder", pt: "Revelar binário no Finder")) {
                                        store.revealInFinder(conn.trust.path)
                                    }
                                }
                                Button(tr("Copy address", pt: "Copiar endereço")) {
                                    let target = conn.remoteEndpoint.isEmpty ? conn.localEndpoint : conn.remoteEndpoint
                                    store.copyToClipboard(target)
                                }
                                if conn.pid > 1 && conn.pid != getpid() {
                                    Divider()
                                    Button(tr("Terminate process...", pt: "Encerrar processo..."), role: .destructive) {
                                        store.requestKillProcess(pid: conn.pid, name: conn.proc)
                                    }
                                }
                            }
                    }
                    .listStyle(.inset(alternatesRowBackgrounds: true))
                }
            }
        } inspector: {
            if let selectedConn {
                makeConnectionInspector(
                    selectedConn,
                    store: store,
                    onClose: {
                        inspectorPresented = false
                        selectedID = nil
                    }
                )
            } else {
                EmptyState(
                    icon: "network",
                    title: tr("No connection selected", pt: "Nenhuma conexão selecionada"),
                    detail: tr(
                        "Select a process to inspect its code signature, binary path, and endpoints.",
                        pt: "Selecione um processo para inspecionar assinatura digital, binário e endpoints."
                    )
                )
                .padding(.horizontal, DS.Space.md)
            }
        }
        .onAppear {
            store.updateLiveNetworkTimer()
        }
        .onDisappear {
            store.stopLiveNetworkTimer()
        }
    }

    private func directionColor(_ dir: NetworkDirection) -> Color {
        switch dir {
        case .listening: return .accentColor
        case .inbound:   return .orange
        case .outbound:  return .secondary
        }
    }

    private func trustColor(_ tier: TrustTier) -> Color {
        switch tier {
        case .apple:              return .secondary
        case .developer:          return .green
        case .adhoc, .unknown:    return .orange
        case .unsigned, .invalid: return .red
        }
    }

    private func connectionRow(_ conn: LiveNetworkConnection) -> some View {
        let endpointText = conn.remoteEndpoint.isEmpty
            ? conn.localEndpoint
            : "\(conn.localEndpoint) → \(conn.remoteEndpoint)"

        return HStack(alignment: .center, spacing: DS.Space.md) {
            StatusPill(text: conn.direction.displayName, color: directionColor(conn.direction))
                .frame(width: 72, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: DS.Space.sm) {
                    Text(conn.proc)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Text("PID \(String(conn.pid))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                    Spacer(minLength: DS.Space.sm)
                    StatusPill(text: conn.trust.label, color: trustColor(conn.trust.tier))
                }

                HStack(spacing: DS.Space.sm) {
                    Text(endpointText)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(minWidth: 0, alignment: .leading)
                    Spacer(minLength: DS.Space.sm)
                    Text(conn.serviceName)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .fixedSize()
                }
            }
        }
        .padding(.vertical, 5)
    }
}
