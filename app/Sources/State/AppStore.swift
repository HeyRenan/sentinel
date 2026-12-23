import AppKit
import Foundation
import SwiftUI

struct ToastMessage: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let icon: String
    let color: Color
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var selectedPage: Page = .resumo {
        didSet { updateLiveNetworkTimer() }
    }
    @Published var eventFilter = 0
    @Published var selectedEventID: String? = nil
    @Published var config = AppConfig() {
        didSet {
            if oldValue.language != config.language {
                L10n.set(config.language)
            }
        }
    }
    @Published var events: [Event] = []
    @Published var liveConnections: [LiveNetworkConnection] = []
    @Published var isLoadingNetwork = false
    @Published var listenerCount = 0
    @Published var posture: Posture?
    @Published var activeSessions: [ActiveSession] = []
    @Published var engineRunning = false
    @Published var updated = Date()

    @Published var locked = true
    @Published var hasPassword = false
    @Published var awayMode = false
    @Published var hidden: Set<String> = []
    @Published var panelClearedTs = ""
    @Published var toggleOverride: [String: Bool] = [:]
    @Published var unlockBlockedUntil: Date? = nil
    @Published var failedUnlockAttempts = 0
    @Published var alertNotice: AlertNotice? = nil
    @Published var pendingConfirm: ConfirmAction? = nil
    @Published var summary = StatusSummary()
    @Published var toast: ToastMessage? = nil
    @Published var isReloading = false
    @Published var isVerifyingChain = false
    @Published var isTogglingSystem = false
    @Published var isAuthenticating = false
    @Published var biometricsAvailable: Bool = false

    let paths: DataPaths
    let engine: SecurityEngine
    var evidenceIndex: [EvidenceEntry] = []
    var toggleAt: [String: Double] = [:]
    var ackDate: Date?
    var networkTimer: Timer?
    var networkInFlight = false
    var toastTask: Task<Void, Never>? = nil
    var autoSaveTask: Task<Void, Never>? = nil
    var mainWindowOpener: (@MainActor () -> Void)? = nil

    init(paths: DataPaths = DataPaths()) {
        self.paths = paths
        let loadedConfig = ConfigRepository.load(from: paths.configFile)
        var initialConfig = loadedConfig
        var passwordExists = KeychainAuthStore.load() != nil
        if !passwordExists, let fileData = try? Data(contentsOf: paths.authFile) {
            passwordExists = true
            if KeychainAuthStore.save(fileData) {
                try? FileManager.default.removeItem(at: paths.authFile)
            }
        }
        if passwordExists {
            initialConfig.onboarded = true
        }
        self.config = initialConfig
        L10n.set(initialConfig.language)
        self.hasPassword = passwordExists
        self.locked = passwordExists
        self.biometricsAvailable = BiometricAuth.canUseBiometrics
        self.engine = SecurityEngine(paths: paths, config: initialConfig)

        loadHidden()
        loadPanelCleared()
        loadAckDate()
        syncEnginePresence()
        wireEngineCallbacks()
        loadInitialDiskState()

        if config.onboarded {
            startEngine()
        }
    }

    func syncEnginePresence() {
        engine.updatePresence(
            awayMode: awayMode,
            hasPassword: hasPassword,
            isOwnerUnlocked: authed
        )
    }

    var isOutsideWorkHoursNow: Bool {
        config.schedule.isOutsideSchedule()
    }

    func toggleAwayMode() {
        awayMode.toggle()
        if awayMode {
            if hasPassword && !locked {
                lockNow()
            } else {
                syncEnginePresence()
            }
            showToast(tr("Away mode enabled", pt: "Modo ausente ativado"), icon: "moon.stars.fill", color: .orange)
        } else {
            syncEnginePresence()
            showToast(tr("Away mode disabled", pt: "Modo ausente desativado"), icon: "sun.max.fill", color: .green)
        }
    }

    private func wireEngineCallbacks() {
        engine.onEvent = { [weak self] event in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if !DataLoader.afterClear(event.ts, clearedTs: self.panelClearedTs) {
                    return
                }
                self.events.append(event)
                if self.events.count > 600 {
                    self.events = Array(self.events.suffix(600))
                }
                self.updated = Date()
                self.refreshDerivedState()
                if event.isCrit {
                    self.refreshEvidenceIndex()
                }
            }
        }
        engine.onPosture = { [weak self] posture in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.posture = posture
                self.updated = Date()
                let postureTs = Double(posture.ts)
                for key in Array(self.toggleOverride.keys) where (self.toggleAt[key].map { postureTs > $0 + 1 } ?? true) {
                    self.toggleOverride[key] = nil
                    self.toggleAt[key] = nil
                }
            }
        }
        engine.onSessions = { [weak self] sessions in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.activeSessions != sessions {
                    self.activeSessions = sessions
                }
            }
        }
        engine.onListenerCount = { [weak self] count in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.listenerCount != count {
                    self.listenerCount = count
                }
            }
        }
    }

    private func loadInitialDiskState() {
        let jsonl = paths.jsonlFile
        let evidDir = paths.evidenceDir
        let cleared = panelClearedTs
        Task {
            let (loadedEvents, loadedEvidence) = await Task.detached(priority: .utility) {
                (
                    DataLoader.loadInitialEvents(from: jsonl, clearedTs: cleared),
                    DataLoader.loadEvidenceIndex(in: evidDir)
                )
            }.value
            // Merge disk history with any live baseline/early alerts emitted while loading.
            var merged: [Event] = []
            merged.reserveCapacity(loadedEvents.count + self.events.count)
            var seen: Set<String> = []
            for event in loadedEvents + self.events where seen.insert(event.id).inserted {
                merged.append(event)
            }
            merged.sort { $0.ts < $1.ts }
            if merged.count > 600 {
                merged = Array(merged.suffix(600))
            }
            self.events = merged
            self.evidenceIndex = loadedEvidence
            self.refreshDerivedState()
        }
    }

    func refreshEvidenceIndex() {
        let evidDir = paths.evidenceDir
        Task {
            let index = await Task.detached(priority: .utility) {
                DataLoader.loadEvidenceIndex(in: evidDir)
            }.value
            self.evidenceIndex = index
        }
    }

    func startEngine() {
        guard !engineRunning else { return }
        engineRunning = true
        engine.notifier.requestAuthorizationIfNeeded()
        engine.start()
    }

    func stopEngine() {
        guard engineRunning else { return }
        engineRunning = false
        engine.stop()
    }

    func showToast(_ text: String, icon: String = "checkmark.circle.fill", color: Color = .green) {
        toastTask?.cancel()
        let next = ToastMessage(text: text, icon: icon, color: color)
        toast = next
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            if self?.toast?.id == next.id {
                self?.toast = nil
            }
        }
    }

    var authed: Bool { config.onboarded && (!hasPassword || !locked) }
    var mainWindows: [NSWindow] {
        NSApp.windows.filter { win in
            guard win.canBecomeMain, !(win is NSPanel) else { return false }
            let className = String(describing: type(of: win))
            if className.contains("MenuBarExtra") || className.contains("StatusBar") {
                return false
            }
            return win.identifier?.rawValue.contains("main") == true || win.title == "Sentinel"
        }
    }
    var isWindowVisible: Bool { mainWindows.contains(where: \.isVisible) }

    var logsProtected: Bool {
        guard let prot = posture?.protected, !prot.isEmpty else { return false }
        return prot.values.allSatisfy { $0 }
    }

    var icon: String {
        if !engineRunning { return "pause.circle" }
        if summary.hasUnackedCritical { return "exclamationmark.shield" }
        if summary.hasUnackedWarning { return "exclamationmark.triangle" }
        return "checkmark.shield"
    }

    var statusWord: String {
        if !engineRunning { return tr("Monitoring paused", pt: "Monitoramento pausado") }
        if summary.hasUnackedCritical { return tr("Critical alert", pt: "Alerta crítico") }
        if summary.hasUnackedWarning { return tr("Needs attention", pt: "Requer atenção") }
        return tr("Protected", pt: "Protegido")
    }

    var statusColor: Color {
        if !engineRunning { return .orange }
        if summary.hasUnackedCritical { return .red }
        if summary.hasUnackedWarning { return .orange }
        return .green
    }

    func refreshEnvironmentState() {
        let bio = BiometricAuth.canUseBiometrics
        if biometricsAvailable != bio {
            biometricsAvailable = bio
        }
        updateLiveNetworkTimer()
    }

    func refreshDerivedState() {
        summary = DataLoader.computeSummary(
            events: events,
            hidden: hidden,
            ackDate: ackDate
        )
    }

    /// Runs live process network polling STRICTLY while the main window is visible on the Rede tab.
    func updateLiveNetworkTimer() {
        let shouldPoll = authed && isWindowVisible && selectedPage == .rede
        if shouldPoll {
            if networkTimer == nil {
                refreshLiveNetwork()
                networkTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self, self.authed, self.isWindowVisible, self.selectedPage == .rede else {
                            self?.stopLiveNetworkTimer()
                            return
                        }
                        self.refreshLiveNetwork()
                    }
                }
            }
        } else {
            stopLiveNetworkTimer()
        }
    }

    func stopLiveNetworkTimer() {
        networkTimer?.invalidate()
        networkTimer = nil
    }

    func refreshLiveNetwork(showSpinner: Bool = false) {
        guard !networkInFlight else { return }
        networkInFlight = true
        if showSpinner { isLoadingNetwork = true }
        let eng = engine
        Task {
            let items = await Task.detached(priority: .utility) {
                eng.snapshotLiveNetwork()
            }.value
            self.networkInFlight = false
            self.isLoadingNetwork = false
            if self.liveConnections != items {
                self.liveConnections = items
            }
        }
    }

    func forceReload(notify: Bool = false) {
        guard !isReloading else { return }
        isReloading = true
        let eng = engine
        let jsonl = paths.jsonlFile
        let evidDir = paths.evidenceDir
        let cleared = panelClearedTs
        let shouldRefreshNet = selectedPage == .rede

        Task {
            await withCheckedContinuation { continuation in
                eng.refreshNow {
                    continuation.resume()
                }
            }
            let (loadedEvents, loadedEvidence) = await Task.detached(priority: .userInitiated) {
                (
                    DataLoader.loadInitialEvents(from: jsonl, clearedTs: cleared),
                    DataLoader.loadEvidenceIndex(in: evidDir)
                )
            }.value
            self.events = loadedEvents
            self.evidenceIndex = loadedEvidence
            self.refreshDerivedState()
            if shouldRefreshNet {
                self.refreshLiveNetwork(showSpinner: false)
            }
            self.updated = Date()
            self.isReloading = false
            if notify {
                self.showToast(tr("Data refreshed", pt: "Dados atualizados"), icon: "arrow.clockwise", color: .accentColor)
            }
        }
    }

    @discardableResult
    func saveConfig(notify: Bool = false) -> Bool {
        autoSaveTask?.cancel()
        autoSaveTask = nil
        let ok = ConfigRepository.save(config, to: paths.configFile)
        if ok {
            L10n.set(config.language)
            engine.recordExpectedConfigHash(SystemProbes.hashFile(paths.configFile.path))
            engine.updateConfig(config)
            if notify {
                showToast(tr("Settings saved", pt: "Configurações salvas"))
            }
        } else {
            alertNotice = AlertNotice(
                title: tr("Failed to save settings", pt: "Falha ao salvar configurações"),
                message: tr("Could not write config.json in \(paths.dataDir.path).", pt: "Não foi possível gravar config.json em \(paths.dataDir.path).")
            )
        }
        return ok
    }

    func scheduleAutoSave() {
        autoSaveTask?.cancel()
        autoSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            self?.saveConfig(notify: false)
        }
    }

    func flushPendingAutoSave() {
        if autoSaveTask != nil {
            saveConfig(notify: false)
        }
    }

    func loadPanelCleared() {
        panelClearedTs = ((try? String(contentsOf: paths.panelClearedFile, encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func loadAckDate() {
        let raw = ((try? String(contentsOf: paths.ackTsFile, encoding: .utf8)) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty {
            ackDate = Formatters.timestamp.date(from: raw)
        }
    }

    func loadHidden() {
        guard let data = try? Data(contentsOf: paths.hiddenFile),
              let ids = try? JSONDecoder().decode([String].self, from: data) else {
            hidden = []
            return
        }
        hidden = Set(ids)
    }

    func saveHidden() {
        if let data = try? JSONEncoder().encode(Array(hidden)) {
            writePrivateAtomically(data, to: paths.hiddenFile, permissions: 0o600)
        }
    }

    func evidenceFile(for event: Event) -> URL? {
        guard event.ts.count >= 19,
              let eventDate = Formatters.timestamp.date(from: event.ts) else {
            return nil
        }
        var best: (URL, Double)?
        for entry in evidenceIndex {
            let delta = abs(entry.ts.timeIntervalSince(eventDate))
            if delta <= 5, best == nil || delta < best!.1 {
                best = (entry.url, delta)
            }
        }
        return best?.0
    }
}
