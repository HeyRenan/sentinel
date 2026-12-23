import Darwin
import Foundation

struct LiveNetworkConnection: Identifiable, Equatable, Sendable {
    let id: String
    let proc: String
    let pid: Int32
    let user: String
    let direction: NetworkDirection
    let localEndpoint: String
    let remoteEndpoint: String
    let port: String
    let serviceName: String
    let trust: BinaryTrust
}

/// Native, event-driven, single-process macOS endpoint security monitor.
final class SecurityEngine: @unchecked Sendable {
    static let plistDirs: [String] = [
        "/Library/LaunchDaemons",
        "/Library/LaunchAgents",
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents").path,
    ]
    static let selfPlists: Set<String> = [
        "com.sentinel.ui.plist",
        "com.sentinel.agent.plist",
        "com.sentinel.netcap.plist",
    ]
    static let rawNetToolProcs: Set<String> = [
        "nc", "ncat", "socat", "telnet",
    ]
    static let shellProcs: Set<String> = [
        "sh", "bash", "zsh", "dash", "ksh", "fish",
    ]
    static let scriptProcs: Set<String> = [
        "python", "python3", "ruby", "perl", "osascript",
    ]
    static let standardWebPorts: Set<String> = [
        "80", "443", "8080", "8443",
    ]
    enum ConfigTamperKind: Equatable, Sendable {
        case none
        case configModified
        case configDeleted
    }

    static func classifyConfigChange(previousHash: String, currentHash: String) -> ConfigTamperKind {
        guard !previousHash.isEmpty else { return .none }
        if currentHash.isEmpty { return .configDeleted }
        if currentHash != previousHash { return .configModified }
        return .none
    }

    static let tunnelProcs: Set<String> = [
        "ngrok", "cloudflared", "autossh", "gost", "frpc", "chisel",
    ]

    static func shouldInspectOutbound(
        procBase: String,
        remotePort: String,
        trust: BinaryTrust,
        isUserTrusted: Bool
    ) -> (inspect: Bool, baseRisk: Int) {
        if rawNetToolProcs.contains(procBase) {
            return (true, 65)
        }
        if shellProcs.contains(procBase) {
            if standardWebPorts.contains(remotePort) && !isSuspiciousLocation(trust.path) {
                return (false, 0)
            }
            return (true, 60)
        }
        if scriptProcs.contains(procBase) {
            if standardWebPorts.contains(remotePort) {
                return (false, 0)
            }
            if !isSuspiciousLocation(trust.path)
                && (trust.tier == .apple || trust.tier == .developer || isUserTrusted || isPackageManagerPath(trust.path)) {
                return (false, 0)
            }
            return (true, 50)
        }
        return (false, 0)
    }

    private static let hostsFile = "/etc/hosts"
    private static let authKeysFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".ssh/authorized_keys").path
    private static let postureIntervalSeconds: TimeInterval = 300
    private static let maintenanceIntervalSeconds: TimeInterval = 600
    private static let maxLogBytes: Int64 = 5 * 1024 * 1024
    private static let archiveKeepDays = 90
    private static let evidenceCapBytes: Int64 = 50 * 1024 * 1024

    let paths: DataPaths
    let chain: HashChainLogger
    let trust: TrustInspector
    let correlator: IncidentCorrelator
    let notifier: LocalNotifier
    private let evidence = EvidenceCapturer(cooldownSeconds: 90.0)

    private let queue = DispatchQueue(label: "com.sentinel.engine", qos: .utility)
    private var timer: DispatchSourceTimer?
    private var pathWatcher: PathWatcher?
    private var authWatcher: AuthStreamWatcher?

    private var isRunning = false
    private var hasBaseline = false
    private var schedule: WorkSchedule = .default
    private var awayMode = false
    private var hasPassword = false
    private var isOwnerUnlocked = true
    private var pollSeconds: Int = 30
    private var remotePorts: Set<Int> = [22, 5900, 5901, 3389, 4040]
    private var ignoredTunnels: Set<String> = []
    private var ignoredListeners: Set<String> = []

    // Baseline state (confined to `queue`)
    private var listenersPrev: [String: TCPListener] = [:]
    private var publicPorts: Set<String> = []
    private var connsPrev: [TCPConnectionKey: TCPConnection] = [:]
    private var plistHashes: [String: String] = [:]
    private var hostsHash = ""
    private var authKeysHash = ""
    private var configHash = ""
    private var authFileExisted = false
    private var cronHash = ""
    private var adminSet: Set<String> = []
    private var togglesState = FastToggles(ssh: false, womp: false, ard: false, firewall: "desconhecido")
    private var corePosture = CorePosture(filevault: nil, sip: nil, gatekeeper: nil)
    private var tunnelAlerted: Set<String> = []
    private var loginsPrev: [LoginSessionKey: String] = [:]
    private var lastPostureAt: TimeInterval = 0
    private var lastMaintenanceAt: TimeInterval = 0

    // Callbacks (delivered off-queue; AppStore hops to @MainActor)
    var onEvent: (@Sendable (Event) -> Void)?
    var onPosture: (@Sendable (Posture) -> Void)?
    var onSessions: (@Sendable ([ActiveSession]) -> Void)?
    var onListenerCount: (@Sendable (Int) -> Void)?

    init(paths: DataPaths, config: AppConfig) {
        self.paths = paths
        self.chain = HashChainLogger(jsonlURL: paths.jsonlFile, logURL: paths.logFile)
        self.trust = TrustInspector(
            trustedTeams: Set(config.trustedTeams),
            trustedPaths: Set(config.trustedPaths)
        )
        self.correlator = IncidentCorrelator(windowSeconds: 600.0)
        self.notifier = LocalNotifier()
        applyConfigLocked(config)
    }

    func updateConfig(_ config: AppConfig) {
        queue.async { [weak self] in
            guard let self else { return }
            let oldPoll = self.pollSeconds
            self.applyConfigLocked(config)
            if self.isRunning && self.pollSeconds != oldPoll {
                self.scheduleTimerLocked()
            }
        }
    }

    private func applyConfigLocked(_ config: AppConfig) {
        schedule = config.schedule
        pollSeconds = max(15, min(300, config.pollSeconds))
        remotePorts = Set(ConfigRepository.parsePorts(config.remotePorts))
        ignoredTunnels = Set(parseCommaList(config.ignoredTunnels))
        ignoredListeners = Set(parseCommaList(config.ignoredListeners))
        trust.updateRules(
            trustedTeams: Set(config.trustedTeams),
            trustedPaths: Set(config.trustedPaths)
        )
        notifier.setEnabled(config.notificationsEnabled)
    }

    func updatePresence(awayMode: Bool, hasPassword: Bool, isOwnerUnlocked: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.awayMode = awayMode
            self.hasPassword = hasPassword
            self.isOwnerUnlocked = isOwnerUnlocked
        }
    }

    func recordExpectedConfigHash(_ hash: String) {
        queue.async { [weak self] in
            self?.configHash = hash
        }
    }

    func recordExpectedAuthFileState(exists: Bool) {
        queue.async { [weak self] in
            self?.authFileExisted = exists
        }
    }

    private func isArmedLocked(at date: Date = Date()) -> Bool {
        schedule.isGuardArmed(
            awayMode: awayMode,
            hasPassword: hasPassword,
            isOwnerUnlocked: isOwnerUnlocked,
            at: date
        )
    }

    func recordSystemWake() {
        queue.async { [weak self] in
            guard let self, self.isRunning, self.isArmedLocked() else { return }
            let now = Date()
            let stamp = Formatters.timestamp.string(from: now)
            let reason = self.awayMode ? tr("Away Mode active", pt: "Modo ausente ativo") : tr("Outside work hours", pt: "Fora do expediente")
            self.emitLocked(
                msg: tr("Mac woke from sleep (\(reason))", pt: "Mac acordou do repouso (\(reason))"),
                alert: true,
                kind: "physical",
                data: ["subtype": "wake_away", "detail": reason],
                crit: false,
                offhours: true,
                title: tr("Mac woke outside work hours", pt: "Mac acordou fora do expediente"),
                summary: "\(reason) · \(formatTimePart(stamp))",
                category: "access",
                risk: 50,
                reasons: [reason]
            )
        }
    }

    func recordScreenUnlocked() {
        queue.async { [weak self] in
            guard let self, self.isRunning, self.isArmedLocked() else { return }
            let correlated = self.correlator.recordAndCorrelate(kind: "physical", title: tr("Screen unlock", pt: "Desbloqueio de tela"))
            let reason = self.awayMode ? tr("Away Mode active", pt: "Modo ausente ativo") : tr("Outside work hours", pt: "Fora do expediente")
            var reasons = [tr("Physical session unlock", pt: "Desbloqueio físico da sessão"), reason]
            if !correlated.isEmpty {
                reasons.append(tr("Correlated with recent event (\(correlated))", pt: "Correlacionado com evento recente (\(correlated))"))
            }
            self.emitLocked(
                msg: tr("Screen unlocked while away (\(reason))", pt: "Tela desbloqueada durante ausência (\(reason))"),
                alert: true,
                kind: "physical",
                data: ["subtype": "screen_unlock", "detail": reason],
                crit: true,
                offhours: true,
                title: tr("Screen unlocked while away", pt: "Tela desbloqueada durante ausência"),
                summary: reason,
                guidance: tr(
                    "Someone unlocked your Mac while outside work hours or in Away Mode. Acknowledge it as legitimate if it was you.",
                    pt: "Alguém desbloqueou a tela do Mac fora do horário configurado ou em modo ausente. Se foi você, confirme como legítimo."
                ),
                category: "access",
                risk: 85,
                reasons: reasons
            )
            self.captureEvidenceLocked("screen_unlock")
        }
    }

    func recordExternalVolumeMounted(name: String, path: String) {
        queue.async { [weak self] in
            guard let self, self.isRunning, self.isArmedLocked() else { return }
            let correlated = self.correlator.recordAndCorrelate(kind: "physical", title: "USB \(name)")
            let (risk, reasons) = scoreRisk(
                base: 65,
                away: false,
                correlatedWith: correlated
            )
            let isCritical = risk >= RiskThreshold.critical
            var allReasons = [tr("External/removable volume mounted while away", pt: "Volume externo/removível conectado durante ausência")] + reasons
            if self.awayMode {
                allReasons.append(tr("Away Mode active", pt: "Modo ausente ativo"))
            }
            self.emitLocked(
                msg: tr("External device mounted: \(name) (\(path))", pt: "Dispositivo externo conectado: \(name) (\(path))"),
                alert: risk >= RiskThreshold.warning,
                kind: "physical",
                data: ["subtype": "usb_mount", "volume": name, "path": path],
                crit: isCritical,
                offhours: true,
                title: tr("External device mounted (\(name))", pt: "Dispositivo externo conectado (\(name))"),
                summary: "\(name) · \(path)",
                category: "access",
                risk: risk,
                reasons: allReasons
            )
            if isCritical {
                self.captureEvidenceLocked("usb_mount")
            }
        }
    }

    func recordFailedPanelUnlock(attemptCount: Int) {
        queue.async { [weak self] in
            guard let self else { return }
            let armed = self.isArmedLocked()
            let isCritical = attemptCount >= 3
            let risk = isCritical ? 85 : 55
            var reasons = [tr("Attempt \(attemptCount) with wrong panel password", pt: "Tentativa \(attemptCount) com senha incorreta no painel")]
            if armed {
                reasons.append(tr("Occurred outside work hours or in Away Mode", pt: "Ocorreu fora do expediente ou em modo ausente"))
            }
            self.emitLocked(
                msg: tr("Incorrect panel password (attempt \(attemptCount))", pt: "Tentativa de senha incorreta no painel (tentativa \(attemptCount))"),
                alert: true,
                kind: "panel_fail",
                data: ["attempts": String(attemptCount)],
                crit: isCritical,
                offhours: armed,
                title: isCritical
                    ? tr("Multiple failed unlock attempts", pt: "Múltiplas falhas de desbloqueio")
                    : tr("Failed panel unlock attempt", pt: "Tentativa de desbloqueio com senha incorreta"),
                summary: tr("Local Sentinel panel · attempt \(attemptCount)", pt: "Painel local do Sentinel · tentativa \(attemptCount)"),
                category: "access",
                risk: risk,
                reasons: reasons
            )
        }
    }

    func start() {
        queue.async { [weak self] in
            guard let self, !self.isRunning else { return }
            self.isRunning = true

            if !self.hasBaseline {
                self.runBaselineLocked()
                self.hasBaseline = true
            } else {
                self.runFastSweepLocked()
                self.runPostureSweepLocked(forceCore: true)
            }

            let pw = PathWatcher(
                plistDirs: Self.plistDirs,
                configPaths: [paths.dataDir.path, paths.configFile.path, paths.authFile.path],
                onPersistChange: { [weak self] in
                    self?.queue.async { self?.checkPersistenceLocked() }
                },
                onBackdoorChange: { [weak self] in
                    self?.queue.async { self?.checkBackdoorFilesLocked() }
                },
                onConfigChange: { [weak self] in
                    self?.queue.async { self?.checkConfigTamperLocked() }
                }
            )
            self.pathWatcher = pw
            pw.start()

            let aw = AuthStreamWatcher { [weak self] ok, service, who, detail in
                self?.queue.async {
                    self?.handleAuthEventLocked(ok: ok, service: service, who: who, detail: detail)
                }
            }
            self.authWatcher = aw
            aw.start()

            self.scheduleTimerLocked()
        }
    }

    func stop() {
        let (pw, aw) = queue.sync { () -> (PathWatcher?, AuthStreamWatcher?) in
            isRunning = false
            timer?.cancel()
            timer = nil
            let p = pathWatcher
            let a = authWatcher
            pathWatcher = nil
            authWatcher = nil
            return (p, a)
        }
        pw?.stop()
        aw?.stop()
    }

    func refreshNow(completion: (@Sendable () -> Void)? = nil) {
        queue.async { [weak self] in
            guard let self else {
                completion?()
                return
            }
            if self.hasBaseline {
                self.runFastSweepLocked()
                self.runPostureSweepLocked(forceCore: true)
            } else {
                self.runBaselineLocked()
                self.hasBaseline = true
            }
            completion?()
        }
    }

    func appendAck(for event: Event) -> Event {
        let digest = event.h ?? ""
        let prefix = String(digest.prefix(12))
        let record = chain.append(
            msg: tr("confirmed legitimate by owner: \(event.kind) (hash \(prefix)…)", pt: "evento confirmado pelo proprietário: \(event.kind) (hash \(prefix)…)"),
            alert: false,
            kind: "ack",
            data: [
                "ack_of": digest,
                "event_kind": event.kind,
                "event_ts": event.ts,
            ],
            crit: false,
            title: tr("Confirmed as legitimate", pt: "Evento confirmado como legítimo"),
            summary: "\(event.humanTitle) · \(event.ts)",
            category: "system"
        )
        onEvent?(record)
        return record
    }

    /// On-demand live process network snapshot (called ONLY while Rede tab is open).
    func snapshotLiveNetwork() -> [LiveNetworkConnection] {
        let snap = SystemProbes.snapshotTCP()
        var results: [LiveNetworkConnection] = []
        results.reserveCapacity(snap.allEntries.count)
        var seen: Set<String> = []

        for entry in snap.allEntries {
            let dedupKey = "\(entry.direction.rawValue)|\(entry.pid)|\(entry.localEndpoint)|\(entry.remoteEndpoint)"
            guard seen.insert(dedupKey).inserted else { continue }
            let binaryTrust = trust.inspectPID(entry.pid)
            results.append(LiveNetworkConnection(
                id: dedupKey,
                proc: entry.proc,
                pid: entry.pid,
                user: entry.user,
                direction: entry.direction,
                localEndpoint: entry.localEndpoint,
                remoteEndpoint: entry.remoteEndpoint,
                port: entry.port,
                serviceName: describePortService(entry.port, proto: "tcp"),
                trust: binaryTrust
            ))
        }

        let order: [NetworkDirection: Int] = [.inbound: 0, .listening: 1, .outbound: 2]
        results.sort { lhs, rhs in
            let lRank = order[lhs.direction] ?? 3
            let rRank = order[rhs.direction] ?? 3
            if lRank != rRank { return lRank < rRank }
            if lhs.proc != rhs.proc { return lhs.proc.localizedCaseInsensitiveCompare(rhs.proc) == .orderedAscending }
            return lhs.port < rhs.port
        }
        return results
    }

    // MARK: - Internal Engine Loops (always on `queue`)

    private func scheduleTimerLocked() {
        timer?.cancel()
        let src = DispatchSource.makeTimerSource(queue: queue)
        src.schedule(
            deadline: .now() + .seconds(pollSeconds),
            repeating: .seconds(pollSeconds),
            leeway: .seconds(5)
        )
        src.setEventHandler { [weak self] in
            self?.tickLocked()
        }
        timer = src
        src.resume()
    }

    private func tickLocked() {
        guard isRunning else { return }
        runFastSweepLocked()

        let now = ProcessInfo.processInfo.systemUptime
        if (now - lastPostureAt) >= Self.postureIntervalSeconds {
            runPostureSweepLocked(forceCore: true)
        } else {
            // Keep fast toggles (SSH/ARD/Firewall/WoL) fresh every cycle without calling fdesetup/csrutil/spctl.
            checkTogglesLocked()
        }

        if (now - lastMaintenanceAt) >= Self.maintenanceIntervalSeconds {
            lastMaintenanceAt = now
            runMaintenanceLocked()
        }
    }

    private func emitLocked(
        msg: String,
        alert: Bool = false,
        kind: String = "info",
        data: [String: String] = [:],
        crit: Bool = false,
        offhours: Bool? = nil,
        title: String? = nil,
        summary: String? = nil,
        guidance: String? = nil,
        category: String? = nil,
        risk: Int? = nil,
        reasons: [String]? = nil
    ) {
        let isOff = offhours ?? isArmedLocked()
        let event = chain.append(
            msg: msg,
            alert: alert,
            kind: kind,
            data: data,
            crit: crit,
            offhours: isOff,
            title: title,
            summary: summary,
            guidance: guidance,
            category: category,
            risk: risk,
            reasons: reasons
        )
        let headline = title ?? event.humanTitle
        if alert && reasons == nil {
            _ = correlator.recordAndCorrelate(kind: kind, title: headline)
        }
        onEvent?(event)
        if alert || crit {
            notifier.send(title: headline, body: summary ?? event.cleanSubtitle, critical: crit)
        }
    }

    private func captureEvidenceLocked(_ tag: String) {
        let dir = paths.evidenceDir
        DispatchQueue.global(qos: .utility).async { [evidence] in
            _ = evidence.capture(in: dir, tag: tag)
        }
    }

    private func runBaselineLocked() {
        let tcp = SystemProbes.snapshotTCP()
        listenersPrev = tcp.listeners
        publicPorts = Set(tcp.listeners.keys)
        connsPrev = tcp.connections
        onListenerCount?(listenersPrev.count)

        plistHashes = SystemProbes.hashDirectories(Self.plistDirs)
        hostsHash = SystemProbes.hashFile(Self.hostsFile)
        authKeysHash = SystemProbes.hashFile(Self.authKeysFile)
        configHash = SystemProbes.hashFile(paths.configFile.path)
        authFileExisted = FileManager.default.fileExists(atPath: paths.authFile.path)
        cronHash = SystemProbes.hashCronAndLoginHook()
        adminSet = SystemProbes.listAdmins()
        loginsPrev = SystemProbes.listActiveLogins()
        publishSessionsLocked(loginsPrev)

        togglesState = SystemProbes.probeFastToggles(publicPorts: publicPorts)
        corePosture = SystemProbes.probeSecurityPosture()
        lastPostureAt = ProcessInfo.processInfo.systemUptime
        lastMaintenanceAt = lastPostureAt
        publishPostureLocked()

        emitLocked(
            msg: tr(
                "Sentinel active · \(listenersPrev.count) listening service(s) · \(plistHashes.count) launch items",
                pt: "Sentinel ativo · \(listenersPrev.count) serviço(s) em escuta · \(plistHashes.count) itens de inicialização"
            ),
            alert: false,
            kind: "info",
            offhours: false,
            title: tr("Monitoring started", pt: "Monitoramento iniciado"),
            summary: tr(
                "Native baseline ready (\(listenersPrev.count) ports, \(plistHashes.count) plists)",
                pt: "Baseline nativo concluído (\(listenersPrev.count) portas, \(plistHashes.count) plists)"
            ),
            category: "system"
        )
        checkBootOutsideScheduleLocked()
    }

    private func checkBootOutsideScheduleLocked() {
        guard schedule.enabled, let bootDate = SystemProbes.getBootDate() else { return }
        // Ignore boots older than 24h so a fresh install never raises a stale alert.
        guard Date().timeIntervalSince(bootDate) <= 86_400 else { return }
        let bootID = SystemProbes.getBootSessionUUID()
        let marker = bootID.isEmpty ? String(Int(bootDate.timeIntervalSince1970)) : bootID
        let existing = (try? String(contentsOf: paths.bootMarkerFile, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard existing != marker else { return }
        _ = writePrivateAtomically(Data(marker.utf8), to: paths.bootMarkerFile, permissions: 0o600)

        if schedule.isOutsideSchedule(at: bootDate) {
            let bootStamp = Formatters.timestamp.string(from: bootDate)
            let windowText = "\(formatHoursMinutes(schedule.workStart))–\(formatHoursMinutes(schedule.workEnd))"
            emitLocked(
                msg: tr("Boot outside work hours: \(bootStamp) (schedule \(windowText))", pt: "Boot fora do expediente: \(bootStamp) (expediente \(windowText))"),
                alert: true,
                kind: "physical",
                data: ["subtype": "boot_away", "detail": "\(tr("Boot at", pt: "Boot em")) \(bootStamp) · \(tr("hours", pt: "expediente")) \(windowText)"],
                crit: false,
                offhours: true,
                title: tr("Boot outside work hours", pt: "Inicialização fora do expediente"),
                summary: "\(tr("Boot at", pt: "Boot em")) \(formatTimePart(bootStamp)) · \(tr("hours", pt: "expediente")) \(windowText)",
                category: "access",
                risk: 65,
                reasons: [tr("Mac booted outside configured work hours", pt: "Mac inicializado fora da janela de expediente configurada")]
            )
        }
    }

    private func runFastSweepLocked() {
        let tcp = SystemProbes.snapshotTCP()
        checkListenersLocked(tcp.listeners)
        checkConnectionsLocked(tcp.connections)
        checkTunnelsLocked()
        checkLoginsLocked()
    }

    private func runPostureSweepLocked(forceCore: Bool) {
        checkTogglesLocked()
        checkAdminsAndCronLocked()
        if forceCore {
            corePosture = SystemProbes.probeSecurityPosture()
            lastPostureAt = ProcessInfo.processInfo.systemUptime
        }
        publishPostureLocked()
    }

    private func publishPostureLocked() {
        let posture = Posture(
            ts: Int(Date().timeIntervalSince1970),
            ssh: togglesState.ssh,
            womp: togglesState.womp,
            ard: togglesState.ard,
            firewall: togglesState.firewall,
            poll: pollSeconds,
            protected: [
                "jsonl": HashChain.isAppendOnly(paths.jsonlFile),
                "log": HashChain.isAppendOnly(paths.logFile),
            ],
            filevault: corePosture.filevault,
            sip: corePosture.sip,
            gatekeeper: corePosture.gatekeeper
        )
        onPosture?(posture)
    }

    private func publishSessionsLocked(_ sessionsMap: [LoginSessionKey: String]) {
        let remote = sessionsMap.compactMap { key, origin -> ActiveSession? in
            guard !origin.isEmpty else { return nil }
            return ActiveSession(user: key.user, tty: key.tty, origin: origin)
        }.sorted { $0.user < $1.user }
        onSessions?(remote)
    }

    private func checkListenersLocked(_ listenersNow: [String: TCPListener]) {
        publicPorts = Set(listenersNow.keys)
        onListenerCount?(listenersNow.count)

        for port in Set(listenersNow.keys).subtracting(listenersPrev.keys).sorted() {
            guard let item = listenersNow[port] else { continue }
            let procTrust = trust.inspectPID(item.pid)
            let isRemotePort = Int(port).map { remotePorts.contains($0) } ?? false
            var baseData = procTrust.asEventData()
            baseData["port"] = port
            baseData["proc"] = item.proc
            baseData["ip"] = item.ip
            baseData["pid"] = String(item.pid)

            let baseName = SystemProbes.extractProcBase(item.proc)
            if ignoredListeners.contains(baseName) || ignoredListeners.contains(item.proc.lowercased()) {
                continue
            }
            if !isRemotePort && (procTrust.tier == .apple || trust.isUserTrusted(procTrust)) {
                continue
            }

            let away = isArmedLocked()
            let correlated = correlator.recordAndCorrelate(kind: "listener", title: tr("Listener \(item.proc):\(port)", pt: "Escuta \(item.proc):\(port)"))
            let (risk, reasons) = scoreRisk(
                base: 35,
                trust: procTrust,
                remotePort: isRemotePort,
                tempLocation: isSuspiciousLocation(procTrust.path),
                away: away,
                correlatedWith: correlated
            )
            if risk < RiskThreshold.warning {
                continue
            }
            let isCritical = risk >= RiskThreshold.critical
            let title = (procTrust.tier == .unsigned || procTrust.tier == .invalid)
                ? tr("Unsigned service listening (\(item.proc))", pt: "Serviço sem assinatura aceitando conexões (\(item.proc))")
                : tr("New listening service (\(item.proc))", pt: "Novo serviço aceitando conexões (\(item.proc))")
            let summary = "\(item.ip):\(port) · \(procTrust.label)"
            let guidance = (procTrust.tier == .unsigned || procTrust.tier == .invalid || procTrust.tier == .adhoc)
                ? tr(
                    "An unverified binary opened a network port. Confirm if expected or terminate the process.",
                    pt: "Binário sem assinatura verificada abriu uma porta de rede. Confirme se é esperado ou encerre o processo."
                )
                : tr(
                    "Process signed by \(procTrust.label) opened port \(port). Click Trust if expected.",
                    pt: "Processo assinado por \(procTrust.label) abriu a porta \(port). Clique em confiar se for esperado."
                )

            emitLocked(
                msg: "LISTENER NOVO exposto: \(item.ip):\(port) -> \(item.proc)",
                alert: true,
                kind: "listener",
                data: baseData,
                crit: isCritical,
                title: title,
                summary: summary,
                guidance: guidance,
                category: "network",
                risk: risk,
                reasons: reasons
            )
            if isCritical {
                captureEvidenceLocked("listener_novo")
            }
        }
        listenersPrev = listenersNow
    }

    private func checkConnectionsLocked(_ connsNow: [TCPConnectionKey: TCPConnection]) {
        let myPID = getpid()
        for (key, info) in connsNow where connsPrev[key] == nil {
            if info.direction == "ENTRADA" {
                let procBase = SystemProbes.extractProcBase(info.proc)
                if ignoredListeners.contains(procBase) || ignoredListeners.contains(info.proc.lowercased()) {
                    continue
                }
                let localPort = SystemProbes.extractPort(info.localAddr)
                let isRemotePort = Int(localPort).map { remotePorts.contains($0) } ?? false
                let procTrust = trust.inspectPID(info.pid)
                if !isRemotePort && (procTrust.tier == .apple || trust.isUserTrusted(procTrust)) {
                    continue
                }
                let away = isArmedLocked()
                let correlated = correlator.recordAndCorrelate(kind: "conn", title: tr("Inbound on \(info.proc)", pt: "Entrada em \(info.proc)"))
                let (risk, reasons) = scoreRisk(
                    base: 45,
                    trust: procTrust,
                    remotePort: isRemotePort,
                    away: away,
                    correlatedWith: correlated
                )
                let isCritical = risk >= RiskThreshold.critical
                var data = procTrust.asEventData()
                data["proc"] = info.proc
                data["pid"] = String(info.pid)
                data["user"] = info.user
                data["dst"] = info.dst
                data["dir"] = info.direction

                emitLocked(
                    msg: "ENTRADA na máquina: \(info.dst) -> \(info.proc) (pid \(info.pid), \(info.user))",
                    alert: risk >= RiskThreshold.warning,
                    kind: "conn",
                    data: data,
                    crit: isCritical,
                    title: tr("Inbound connection received (\(info.proc))", pt: "Conexão de entrada recebida (\(info.proc))"),
                    summary: "\(info.dst) · \(procTrust.label)",
                    guidance: tr(
                        "Another machine connected to a local service on this Mac. Verify the source and process listed.",
                        pt: "Outra máquina conectou-se a um serviço local neste Mac. Verifique a origem e o processo listado."
                    ),
                    category: "network",
                    risk: risk,
                    reasons: reasons
                )
                if isCritical {
                    captureEvidenceLocked("entrada")
                }
                continue
            }

            if info.remoteIP.hasPrefix("127.") || info.remoteIP == "::1" || info.remoteIP.hasPrefix("fe80") || info.pid == myPID {
                continue
            }

            let procBase = SystemProbes.extractProcBase(info.proc)
            guard Self.rawNetToolProcs.contains(procBase)
                || Self.shellProcs.contains(procBase)
                || Self.scriptProcs.contains(procBase) else {
                continue
            }

            let procTrust = trust.inspectPID(info.pid)
            let decision = Self.shouldInspectOutbound(
                procBase: procBase,
                remotePort: info.remotePort,
                trust: procTrust,
                isUserTrusted: trust.isUserTrusted(procTrust)
            )
            guard decision.inspect else { continue }

            let away = isArmedLocked()
            let correlated = correlator.recordAndCorrelate(kind: "revshell", title: tr("Outbound from \(info.proc)", pt: "Conexão de \(info.proc)"))
            let (risk, reasons) = scoreRisk(
                base: decision.baseRisk,
                trust: procTrust,
                tempLocation: isSuspiciousLocation(procTrust.path),
                away: away,
                correlatedWith: correlated
            )
            guard risk >= RiskThreshold.warning else { continue }
            let isCritical = risk >= RiskThreshold.critical

            var data = procTrust.asEventData()
            data["proc"] = info.proc
            data["pid"] = String(info.pid)
            data["user"] = info.user
            data["dst"] = info.dst
            data["dir"] = info.direction

            emitLocked(
                msg: "POSSIVEL REVERSE-SHELL: \(info.proc) -> \(info.dst) (pid \(info.pid), \(info.user))",
                alert: true,
                kind: "revshell",
                data: data,
                crit: isCritical,
                title: tr("Shell or script with external connection (\(info.proc))", pt: "Shell ou script com conexão externa (\(info.proc))"),
                summary: "\(info.dst) · \(procTrust.label)",
                guidance: tr(
                    "A shell or script interpreter opened an external connection outside standard web ports. Terminate it if unrecognized.",
                    pt: "Um interpretador de shell ou script estabeleceu conexão externa fora de porta web padrão. Encerre o processo se não reconhecer a atividade."
                ),
                category: "network",
                risk: risk,
                reasons: reasons
            )
            if isCritical {
                captureEvidenceLocked("revshell")
            }
        }
        connsPrev = connsNow
    }

    private func checkTunnelsLocked() {
        let activeMap = SystemProbes.listRunningTunnels(matching: Self.tunnelProcs)
        let alertable = Set(activeMap.keys).subtracting(ignoredTunnels)
        tunnelAlerted.formIntersection(alertable)

        for proc in alertable.subtracting(tunnelAlerted).sorted() {
            let exePath = activeMap[proc] ?? ""
            let procTrust = exePath.hasPrefix("/")
                ? trust.inspectPath(exePath)
                : BinaryTrust(path: exePath, tier: .unknown)
            var data = procTrust.asEventData()
            data["proc"] = proc

            if trust.isUserTrusted(procTrust) {
                tunnelAlerted.insert(proc)
                continue
            }

            let away = isArmedLocked()
            let correlated = correlator.recordAndCorrelate(kind: "tunel", title: tr("Reverse tunnel \(proc)", pt: "Túnel reverso \(proc)"))
            let (risk, reasons) = scoreRisk(
                base: 50,
                trust: procTrust,
                tempLocation: isSuspiciousLocation(procTrust.path),
                away: away,
                correlatedWith: correlated
            )
            let isCritical = risk >= RiskThreshold.critical
            let title = tr("Active reverse tunnel (\(proc))", pt: "Túnel reverso ativo (\(proc))")
            let summary = "\(proc) · \(procTrust.label)"
            let guidance = tr(
                "A reverse tunnel exposes local services to the internet. Confirm you started this process or add it to ignored tunnels.",
                pt: "Um túnel reverso expõe serviços locais para a internet. Confirme se você iniciou este processo ou adicione-o à lista de ignorados."
            )

            emitLocked(
                msg: "TUNEL REVERSO RODANDO: \(proc) (\(procTrust.label))",
                alert: risk >= RiskThreshold.warning,
                kind: "tunel",
                data: data,
                crit: isCritical,
                title: title,
                summary: summary,
                guidance: guidance,
                category: "network",
                risk: risk,
                reasons: reasons
            )
            if isCritical {
                captureEvidenceLocked("tunel")
            }
            tunnelAlerted.insert(proc)
        }
    }

    private func checkLoginsLocked() {
        let cur = SystemProbes.listActiveLogins()
        for (key, origin) in cur {
            if let prevOrigin = loginsPrev[key], prevOrigin == origin {
                continue
            }
            if !origin.isEmpty {
                emitLocked(
                    msg: "LOGIN REMOTO: \(key.user)@\(key.tty) de \(origin)",
                    alert: true,
                    kind: "login",
                    data: ["user": key.user, "tty": key.tty, "origem": origin, "subtype": "remote"],
                    crit: true,
                    title: tr("Remote session started", pt: "Sessão remota iniciada"),
                    summary: "\(key.user)@\(key.tty) · \(tr("from", pt: "de")) \(origin)",
                    category: "access"
                )
                captureEvidenceLocked("login_remoto")
            }
        }
        loginsPrev = cur
        publishSessionsLocked(cur)
    }

    private func handleAuthEventLocked(ok: Bool, service: String, who: String, detail: String) {
        let data: [String: String] = [
            "servico": service,
            "detalhe": detail,
            "subtype": ok ? "auth_ok" : "auth_fail",
        ]
        if ok {
            emitLocked(
                msg: "\(service): login ACEITO — \(who)",
                alert: true,
                kind: "auth",
                data: data,
                crit: true,
                title: tr("Remote login accepted (\(service))", pt: "Login remoto autenticado (\(service))"),
                summary: who,
                category: "access"
            )
            captureEvidenceLocked("auth_ok")
            checkLoginsLocked()
        } else {
            emitLocked(
                msg: "\(service): falha de login — \(who)",
                alert: true,
                kind: "auth",
                data: data,
                crit: false,
                title: tr("Authentication failed (\(service))", pt: "Falha de autenticação (\(service))"),
                summary: who,
                category: "access"
            )
        }
    }

    private func handlePlistEventLocked(path fp: String, isNew: Bool) -> Bool {
        let fileName = URL(fileURLWithPath: fp).lastPathComponent
        if Self.selfPlists.contains(fileName) { return false }

        let targetExe = extractPlistExecutable(fp)
        let exeTrust = targetExe.isEmpty ? BinaryTrust(path: "", tier: .unknown) : trust.inspectPath(targetExe)
        var data = exeTrust.asEventData()
        data["path"] = fp
        data["subtype"] = isNew ? "plist_new" : "plist_changed"

        if exeTrust.tier == .apple || trust.isUserTrusted(exeTrust) {
            emitLocked(
                msg: isNew ? "persistencia confiavel adicionada: \(fp)" : "persistencia confiavel alterada: \(fp)",
                alert: false,
                kind: "persist",
                data: data,
                crit: false,
                title: isNew
                    ? tr("Trusted launch item (\(exeTrust.label))", pt: "Item de inicialização confiável (\(exeTrust.label))")
                    : tr("Trusted launch item updated (\(exeTrust.label))", pt: "Item de inicialização confiável atualizado (\(exeTrust.label))"),
                summary: "\(fileName) · \(exeTrust.label)",
                category: "system"
            )
            return false
        }

        let away = isArmedLocked()
        let corrTitle = isNew
            ? tr("New persistence (\(fileName))", pt: "Persistência nova (\(fileName))")
            : tr("Modified persistence (\(fileName))", pt: "Persistência alterada (\(fileName))")
        let correlated = correlator.recordAndCorrelate(kind: "persist", title: corrTitle)
        let (risk, reasons) = scoreRisk(
            base: 40,
            trust: exeTrust,
            tempLocation: isSuspiciousLocation(targetExe),
            away: away,
            correlatedWith: correlated
        )
        let isCritical = risk >= RiskThreshold.critical
        let guidance: String
        if !isNew {
            guidance = tr(
                "An existing launch plist was modified. Confirm it matches a legitimate app update.",
                pt: "Um plist existente de inicialização foi modificado. Verifique se corresponde a uma atualização legítima."
            )
        } else if exeTrust.tier == .unsigned || exeTrust.tier == .invalid || exeTrust.tier == .adhoc {
            guidance = tr(
                "A launch item was added pointing to an unverified binary. Review it immediately.",
                pt: "Um serviço de inicialização foi adicionado apontando para um binário sem assinatura verificada. Revise imediatamente."
            )
        } else {
            guidance = tr(
                "New launch item signed by \(exeTrust.label). Trust the developer if expected.",
                pt: "Novo serviço de inicialização assinado por \(exeTrust.label). Confie no desenvolvedor se for esperado."
            )
        }

        emitLocked(
            msg: isNew ? "PERSISTENCIA NOVA: \(fp)" : "PERSISTENCIA ALTERADA: \(fp)",
            alert: risk >= RiskThreshold.warning,
            kind: "persist",
            data: data,
            crit: isCritical,
            title: isNew
                ? tr("New launch item (\(exeTrust.label))", pt: "Novo item de inicialização (\(exeTrust.label))")
                : tr("Launch item modified (\(exeTrust.label))", pt: "Item de inicialização alterado (\(exeTrust.label))"),
            summary: "\(fileName) · \(targetExe.isEmpty ? fp : targetExe)",
            guidance: guidance,
            category: "system",
            risk: risk,
            reasons: reasons
        )
        return isCritical
    }

    private func checkPersistenceLocked() {
        let current = SystemProbes.hashDirectories(Self.plistDirs)
        var captured = false

        for fp in Set(current.keys).subtracting(plistHashes.keys).sorted() {
            if handlePlistEventLocked(path: fp, isNew: true) {
                captured = true
            }
        }

        for fp in Set(plistHashes.keys).intersection(current.keys).sorted() where current[fp] != plistHashes[fp] {
            if handlePlistEventLocked(path: fp, isNew: false) {
                captured = true
            }
        }

        for fp in Set(plistHashes.keys).subtracting(current.keys).sorted() {
            let fileName = URL(fileURLWithPath: fp).lastPathComponent
            if Self.selfPlists.contains(fileName) { continue }
            emitLocked(
                msg: "persistencia removida: \(fp)",
                alert: false,
                kind: "persist",
                data: ["path": fp, "subtype": "plist_removed"],
                title: tr("Launch item removed", pt: "Item de inicialização removido"),
                summary: fileName,
                category: "system"
            )
        }

        plistHashes = current
        if captured {
            captureEvidenceLocked("persist")
        }
    }

    private func checkBackdoorFilesLocked() {
        let hostsDigest = SystemProbes.hashFile(Self.hostsFile)
        if !hostsDigest.isEmpty && !hostsHash.isEmpty && hostsDigest != hostsHash {
            emitLocked(
                msg: "/etc/hosts MUDOU — possível sequestro de domínio",
                alert: true,
                kind: "persist",
                data: ["path": Self.hostsFile, "subtype": "hosts"],
                crit: true,
                title: tr("/etc/hosts modified", pt: "Arquivo /etc/hosts alterado"),
                summary: Self.hostsFile,
                category: "system"
            )
            captureEvidenceLocked("hosts")
        }
        if !hostsDigest.isEmpty {
            hostsHash = hostsDigest
        }

        let authDigest = SystemProbes.hashFile(Self.authKeysFile)
        if authDigest != authKeysHash {
            if !authDigest.isEmpty {
                emitLocked(
                    msg: "~/.ssh/authorized_keys MUDOU — nova chave SSH autorizada",
                    alert: true,
                    kind: "persist",
                    data: ["path": Self.authKeysFile, "subtype": "authkeys"],
                    crit: true,
                    title: tr("SSH authorized_keys modified", pt: "Chave SSH autorizada alterada"),
                    summary: Self.authKeysFile,
                    category: "access"
                )
                captureEvidenceLocked("authkeys")
            } else if !authKeysHash.isEmpty {
                emitLocked(
                    msg: "~/.ssh/authorized_keys removido",
                    alert: false,
                    kind: "persist",
                    data: ["path": Self.authKeysFile, "subtype": "authkeys_removed"],
                    title: tr("authorized_keys removed", pt: "Arquivo authorized_keys removido"),
                    summary: Self.authKeysFile,
                    category: "access"
                )
            }
            authKeysHash = authDigest
        }
    }

    private func checkConfigTamperLocked() {
        let currentHash = SystemProbes.hashFile(paths.configFile.path)
        switch Self.classifyConfigChange(previousHash: configHash, currentHash: currentHash) {
        case .configModified:
            emitLocked(
                msg: "config.json alterado externamente",
                alert: true,
                kind: "tamper",
                data: ["path": paths.configFile.path, "subtype": "config_modified"],
                crit: true,
                title: tr("Sentinel config.json modified externally", pt: "Arquivo config.json alterado externamente"),
                summary: paths.configFile.path,
                category: "system",
                risk: 90,
                reasons: [tr("Configuration modified outside Sentinel", pt: "Configuração alterada fora do Sentinel")]
            )
            captureEvidenceLocked("config_tamper")
            configHash = currentHash
        case .configDeleted:
            emitLocked(
                msg: "config.json removido externamente",
                alert: true,
                kind: "tamper",
                data: ["path": paths.configFile.path, "subtype": "config_deleted"],
                crit: true,
                title: tr("Sentinel config.json deleted", pt: "Arquivo config.json do Sentinel removido"),
                summary: paths.configFile.path,
                category: "system",
                risk: 90,
                reasons: [tr("Configuration file deleted outside Sentinel", pt: "Arquivo de configuração removido fora do Sentinel")]
            )
            captureEvidenceLocked("config_deleted")
            configHash = ""
        case .none:
            if configHash.isEmpty && !currentHash.isEmpty {
                configHash = currentHash
            }
        }

        let authExistsNow = FileManager.default.fileExists(atPath: paths.authFile.path)
        if authFileExisted && !authExistsNow {
            emitLocked(
                msg: "panel.auth removido externamente",
                alert: true,
                kind: "tamper",
                data: ["path": paths.authFile.path, "subtype": "auth_deleted"],
                crit: true,
                title: tr("Sentinel panel.auth deleted", pt: "Arquivo panel.auth do Sentinel removido"),
                summary: paths.authFile.path,
                category: "system",
                risk: 95,
                reasons: [tr("Legacy password file deleted outside Sentinel", pt: "Arquivo de senha removido fora do Sentinel")]
            )
            captureEvidenceLocked("auth_deleted")
        }
        authFileExisted = authExistsNow
    }

    private func checkTogglesLocked() {
        let next = SystemProbes.probeFastToggles(publicPorts: publicPorts)
        if next.ssh && !togglesState.ssh {
            emitLocked(
                msg: "SSH LIGOU na máquina — porta 22 exposta",
                alert: true,
                kind: "toggle",
                data: ["subtype": "ssh_on"],
                crit: true,
                title: tr("Remote Login (SSH) enabled", pt: "Acesso remoto SSH ativado"),
                summary: tr("Port 22 exposed", pt: "Porta 22 exposta"),
                category: "access"
            )
            captureEvidenceLocked("ssh_on")
        }
        if next.womp && !togglesState.womp {
            emitLocked(
                msg: "WAKE-ON-LAN LIGOU",
                alert: true,
                kind: "toggle",
                data: ["subtype": "womp_on"],
                crit: false,
                title: tr("Wake-on-LAN enabled", pt: "Wake-on-LAN ativado"),
                summary: "pmset womp = 1",
                category: "system"
            )
        }
        if next.ard && !togglesState.ard {
            emitLocked(
                msg: "SCREEN SHARING/ARD LIGOU — porta 5900 exposta",
                alert: true,
                kind: "toggle",
                data: ["subtype": "ard_on"],
                crit: true,
                title: tr("Screen Sharing enabled", pt: "Compartilhamento de tela ativado"),
                summary: tr("Port 5900 exposed", pt: "Porta 5900 exposta"),
                category: "access"
            )
            captureEvidenceLocked("ard_on")
        }
        if next.firewall == "off" && togglesState.firewall != "off" {
            emitLocked(
                msg: "FIREWALL DESLIGOU",
                alert: true,
                kind: "toggle",
                data: ["subtype": "fw_off"],
                crit: true,
                title: tr("Firewall disabled", pt: "Firewall desativado"),
                summary: tr("Application Firewall turned off", pt: "Application Firewall desligado"),
                category: "system"
            )
        }
        if next != togglesState {
            togglesState = next
            publishPostureLocked()
        }
    }

    private func checkAdminsAndCronLocked() {
        let adminsNow = SystemProbes.listAdmins()
        for user in adminsNow.subtracting(adminSet).sorted() {
            emitLocked(
                msg: "ADMIN NOVO: \(user)",
                alert: true,
                kind: "admin",
                data: ["user": user],
                crit: true,
                title: tr("New administrator added", pt: "Novo administrador adicionado"),
                summary: tr("Account: \(user)", pt: "Conta: \(user)"),
                category: "access"
            )
            captureEvidenceLocked("admin_novo")
        }
        adminSet = adminsNow

        let cronNow = SystemProbes.hashCronAndLoginHook()
        if !cronHash.isEmpty && cronNow != cronHash {
            emitLocked(
                msg: "CRON/LOGINHOOK mudou",
                alert: true,
                kind: "persist",
                data: ["subtype": "cron"],
                crit: false,
                title: tr("Scheduled task (cron/login hook) changed", pt: "Tarefa agendada (cron/loginhook) alterada"),
                summary: tr("Change detected in crontab or loginwindow hooks", pt: "Alteração em crontab ou loginwindow hooks"),
                category: "system"
            )
        }
        cronHash = cronNow
    }

    private func runMaintenanceLocked() {
        if let archived = chain.rotateIfNeeded(baseDir: paths.dataDir, maxBytes: Self.maxLogBytes) {
            emitLocked(
                msg: "logs rotacionados (gzip) -> arquivo/\(archived)",
                alert: false,
                kind: "info",
                title: tr("Log rotation completed", pt: "Rotação de logs concluída"),
                summary: "arquivo/\(archived)",
                category: "system"
            )
        }
        StorageRetention.pruneByAge(directory: paths.dataDir.appendingPathComponent("arquivo"), keepDays: Self.archiveKeepDays)
        StorageRetention.pruneByCap(directory: paths.evidenceDir, capBytes: Self.evidenceCapBytes)
        StorageRetention.trimFileIfBig(paths.dataDir.appendingPathComponent("ui.out.log"))
        StorageRetention.trimFileIfBig(paths.dataDir.appendingPathComponent("ui.err.log"))
    }
}
