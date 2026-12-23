import SwiftUI

struct RootView: View {
    @ObservedObject private var store = AppStore.shared

    private var confirmPresented: Binding<Bool> {
        Binding(
            get: { store.pendingConfirm != nil },
            set: { if !$0 { store.pendingConfirm = nil } }
        )
    }

    private var noticePresented: Binding<Bool> {
        Binding(
            get: { store.alertNotice != nil },
            set: { if !$0 { store.alertNotice = nil } }
        )
    }

    var body: some View {
        Group {
            if !store.config.onboarded {
                OnboardingView(store: store)
            } else if store.locked {
                LockView(store: store)
            } else {
                WorkspaceView(store: store)
            }
        }
        .alert(
            store.pendingConfirm?.title ?? "",
            isPresented: confirmPresented,
            presenting: store.pendingConfirm
        ) { action in
            Button(action.confirmLabel, role: .destructive) {
                store.runConfirmedAction(action)
            }
            Button(tr("Cancel", pt: "Cancelar"), role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
        .background(
            Color.clear.alert(
                store.alertNotice?.title ?? "",
                isPresented: noticePresented,
                presenting: store.alertNotice
            ) { notice in
                if let actionTitle = notice.actionTitle, let actionURL = notice.actionURL {
                    Button(actionTitle) { NSWorkspace.shared.open(actionURL) }
                    Button(tr("Close", pt: "Fechar"), role: .cancel) {}
                } else {
                    Button(tr("Close", pt: "Fechar"), role: .cancel) {}
                }
            } message: { notice in
                Text(notice.message)
            }
        )
        .overlay(alignment: .bottomTrailing) {
            if let toast = store.toast {
                HStack(spacing: DS.Space.sm) {
                    Image(systemName: toast.icon)
                        .foregroundStyle(toast.color)
                    Text(toast.text)
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, DS.Space.md + 2)
                .padding(.vertical, DS.Space.sm)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(DS.borderColor, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
                .padding(DS.Space.lg)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: store.toast?.id)
    }
}

private struct WorkspaceView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(store: store)
                .frame(width: 210)
                .frame(maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            pageView
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(store.selectedPage.displayName)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if store.summary.unackedAlertCount > 0 {
                    Button {
                        store.acknowledge()
                    } label: {
                        Label(tr("Acknowledge (\(store.summary.unackedAlertCount))", pt: "Confirmar (\(store.summary.unackedAlertCount))"), systemImage: "checkmark.circle")
                    }
                    .help(tr("Mark pending alerts as reviewed", pt: "Marca os alertas pendentes como revisados"))
                }
                Button {
                    store.forceReload(notify: true)
                } label: {
                    if store.isReloading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(store.isReloading)
                .help(tr("Refresh posture now (⌘R)", pt: "Atualizar postura agora (⌘R)"))
            }
        }
    }

    @ViewBuilder
    private var pageView: some View {
        switch store.selectedPage {
        case .resumo:  SummaryView(store: store)
        case .eventos: EventsView(store: store)
        case .rede:    NetworkView(store: store)
        case .config:  SettingsView(store: store)
        }
    }
}

private struct SidebarView: View {
    @ObservedObject var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.lg) {
                    sidebarSection(tr("Monitoring", pt: "Monitoramento"), pages: [.resumo, .eventos, .rede])
                    sidebarSection(tr("System", pt: "Sistema"), pages: [.config])
                }
                .padding(.horizontal, DS.Space.sm + 2)
                .padding(.vertical, DS.Space.md)
            }

            Divider()

            VStack(alignment: .leading, spacing: DS.Space.sm) {
                HStack(spacing: DS.Space.sm) {
                    StatusDot(color: store.statusColor, size: 7)
                    Text(store.statusWord)
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(String(formatTimePart(Formatters.timestamp.string(from: store.updated)).prefix(5)))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                HStack(spacing: DS.Space.sm) {
                    Button {
                        store.pauseToggle()
                    } label: {
                        Label(
                            store.engineRunning ? tr("Pause", pt: "Pausar") : tr("Resume", pt: "Ativar"),
                            systemImage: store.engineRunning ? "pause.fill" : "play.fill"
                        )
                        .font(.caption)
                        .frame(maxWidth: .infinity)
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
                        .help(tr("Lock panel (⌘L)", pt: "Bloquear painel (⌘L)"))
                    }
                }
            }
            .padding(DS.Space.md)
        }
    }

    private func sidebarSection(_ title: String, pages: [Page]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, DS.Space.sm)
                .padding(.bottom, 4)

            ForEach(pages) { page in
                SidebarNavButton(
                    page: page,
                    isSelected: store.selectedPage == page,
                    badge: badgeCount(for: page)
                ) {
                    store.selectedPage = page
                }
            }
        }
    }

    private func badgeCount(for page: Page) -> Int? {
        switch page {
        case .eventos: return store.summary.unackedAlertCount
        case .rede:    return store.listenerCount
        default:       return nil
        }
    }
}

private struct SidebarNavButton: View {
    let page: Page
    let isSelected: Bool
    let badge: Int?
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.sm) {
                Image(systemName: page.icon)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .frame(width: 18)

                Text(page.displayName)
                    .font(.callout.weight(isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.88))
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge, badge > 0 {
                    Text("\(badge)")
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(page == .eventos ? Color.white : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(
                            page == .eventos ? Color.orange : Color.secondary.opacity(0.14),
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, DS.Space.sm)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.sm, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.14)
                            : (isHovered ? Color.primary.opacity(0.05) : Color.clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
