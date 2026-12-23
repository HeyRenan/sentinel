import Darwin
import Foundation

private func check(_ condition: Bool, _ message: String) {
    if !condition {
        fputs("FAIL: \(message)\n", stderr)
        exit(1)
    }
}

@main
struct SwiftTests {
    static func main() throws {
        L10n.set(.pt)
        defer { L10n.set(.auto) }
        try testPasswordAuth()
        try testLegacyAuthUpgradeFlag()
        testKeychainAuthStore()
        try testConfigRoundtrip()
        testFormattersAndCatalog()
        try testLocalizationSwitching()
        try testHashChainAndCompatibility()
        try testTrustInspectorAndRiskScoring()
        testSystemProbesAndParsers()
        testWatcherParsers()
        try testDataLoaderSummary()
        print("All Sentinel native Swift tests passed.")
    }

    private static func testPasswordAuth() throws {
        guard let payload = PasswordAuth.makeAuthPayload(password: "segredo-123") else {
            check(false, "makeAuthPayload returned nil")
            return
        }
        let ok = PasswordAuth.verify(password: "segredo-123", authData: payload)
        check(ok.isValid && !ok.needsUpgrade, "PBKDF2 password verification should succeed without upgrade")

        let wrong = PasswordAuth.verify(password: "errada", authData: payload)
        check(!wrong.isValid && !wrong.needsUpgrade, "Wrong password must fail without upgrade flag")

        let emptyPw = PasswordAuth.verify(password: "", authData: payload)
        check(!emptyPw.isValid, "Empty password must never verify")

        let badAlg: [String: Any] = ["alg": "unknown-alg", "salt": Data("s".utf8).base64EncodedString(), "iters": 10, "hash": Data("h".utf8).base64EncodedString()]
        let badAlgData = try JSONSerialization.data(withJSONObject: badAlg)
        check(!PasswordAuth.verify(password: "abc", authData: badAlgData).isValid, "Unknown algorithm must fail")

        let overflowIters: [String: Any] = ["alg": PasswordAuth.currentAlgorithm, "salt": Data("s".utf8).base64EncodedString(), "iters": Int.max, "hash": Data("h".utf8).base64EncodedString()]
        let overflowData = try JSONSerialization.data(withJSONObject: overflowIters)
        check(!PasswordAuth.verify(password: "abc", authData: overflowData).isValid, "Overflow iterations must fail safely")
    }

    private static func testLegacyAuthUpgradeFlag() throws {
        let salt = Data("salt-legacy".utf8)
        let iters = 10
        let digest = PasswordAuth.legacyHash(password: "abc123", salt: salt, iterations: iters)
        let legacyObj: [String: Any] = [
            "salt": salt.base64EncodedString(),
            "iters": iters,
            "hash": digest.base64EncodedString(),
        ]
        let data = try JSONSerialization.data(withJSONObject: legacyObj)
        let verified = PasswordAuth.verify(password: "abc123", authData: data)
        check(verified.isValid && verified.needsUpgrade, "Legacy hash must verify and request upgrade")
        check(!PasswordAuth.verify(password: "nope", authData: data).isValid, "Invalid legacy password must fail")
    }

    private static func testKeychainAuthStore() {
        let svc = "com.sentinel.panel.auth.test.\(UUID().uuidString)"
        defer { _ = KeychainAuthStore.delete(service: svc) }
        let sample = Data("payload-v1".utf8)
        guard KeychainAuthStore.save(sample, service: svc) else {
            // Headless CI environments may not unlock the login keychain; skip cleanly.
            return
        }
        check(KeychainAuthStore.load(service: svc) == sample, "KeychainAuthStore must load saved payload")
        let updated = Data("payload-v2".utf8)
        check(KeychainAuthStore.save(updated, service: svc), "KeychainAuthStore must update existing payload")
        check(KeychainAuthStore.load(service: svc) == updated, "KeychainAuthStore must return updated payload")
        check(KeychainAuthStore.delete(service: svc), "KeychainAuthStore must delete payload")
        check(KeychainAuthStore.load(service: svc) == nil, "Deleted Keychain entry must return nil")
    }

    private static func testConfigRoundtrip() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        check(ConfigRepository.parsePorts("22, 443; 0, 70000, 22, abc") == [22, 443], "parsePorts must validate range and dedupe")

        let configURL = tmpDir.appendingPathComponent("config.json")
        let initial: [String: Any] = [
            "poll_seconds": 45,
            "legacy_extra": "keep-me",
        ]
        try JSONSerialization.data(withJSONObject: initial).write(to: configURL)

        var cfg = ConfigRepository.load(from: configURL)
        check(cfg.language == .auto, "Default language should be .auto")
        check(cfg.pollSeconds == 45, "pollSeconds should load")
        check(cfg.scheduleEnabled == true, "scheduleEnabled defaults to true")
        check(cfg.workDays == [2, 3, 4, 5, 6], "Default workDays should be Mon-Fri")
        check(cfg.notificationsEnabled == true, "notificationsEnabled defaults to true")
        cfg.language = .en
        cfg.scheduleEnabled = false
        cfg.workStart = 540
        cfg.workEnd = 1140
        cfg.workDays = [7, 2, 2, 99, 0]
        cfg.notificationsEnabled = false
        cfg.trustedTeams = ["ab12cd34ef"]
        cfg.trustedPaths = ["/opt/homebrew/bin/node"]
        cfg.ignoredListeners = "node, caddy"
        check(ConfigRepository.save(cfg, to: configURL), "ConfigRepository.save must succeed")

        let rawAfter = try Data(contentsOf: configURL)
        let jsonAfter = try JSONSerialization.jsonObject(with: rawAfter) as? [String: Any]
        check(jsonAfter?["legacy_extra"] as? String == "keep-me", "Unknown keys must be preserved")

        let reloaded = ConfigRepository.load(from: configURL)
        check(reloaded.language == .en, "Saved language must reload")
        check(reloaded.scheduleEnabled == false, "Saved scheduleEnabled must reload")
        check(reloaded.workStart == 540 && reloaded.workEnd == 1140, "Saved workStart/workEnd must reload")
        check(reloaded.workDays == [2, 7], "workDays must validate, dedupe, and sort")
        check(reloaded.notificationsEnabled == false, "Saved notificationsEnabled must reload")
        check(reloaded.trustedTeams == ["AB12CD34EF"], "Trusted teams must normalize to uppercase")
        check(reloaded.trustedPaths == ["/opt/homebrew/bin/node"], "Trusted paths must reload")
        check(reloaded.ignoredListeners == "caddy, node", "Ignored listeners must sort and dedupe")
        check(DataPaths(home: tmpDir, dataDirOverride: tmpDir.path).dataDir.path == tmpDir.path, "DataPaths must honor override")
    }

    private static func testFormattersAndCatalog() {
        check(formatHoursMinutes(480) == "08:00", "480 min must format as 08:00")
        check(formatShortDay("2026-05-01") == "01/05", "formatShortDay must use dd/MM in PT")
        check(formatTimePart("2026-05-01 14:30") == "14:30", "formatTimePart must handle 16-char timestamps")
        check(formatTimePart("2026-05-01 14:30:12") == "14:30:12", "formatTimePart must handle 19-char timestamps")
        check(describePortService("443", proto: "tcp") == "HTTPS", "Port 443 must map to HTTPS")
        check(describePortService("22", proto: "tcp") == "SSH", "Port 22 must map to SSH")

        // WorkSchedule & Guard arming rules
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let schedule = WorkSchedule(enabled: true, workStart: 8 * 60, workEnd: 18 * 60, workDays: [2, 3, 4, 5, 6])
        let mondayNoon = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 12, minute: 0))! // Monday
        let mondayNight = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 21, minute: 30))!
        let saturdayNoon = cal.date(from: DateComponents(year: 2026, month: 5, day: 2, hour: 12, minute: 0))! // Saturday
        check(!schedule.isOutsideSchedule(at: mondayNoon, calendar: cal), "Monday noon must be inside schedule")
        check(schedule.isOutsideSchedule(at: mondayNight, calendar: cal), "Monday 21:30 must be outside schedule")
        check(schedule.isOutsideSchedule(at: saturdayNoon, calendar: cal), "Saturday must be outside schedule")

        let overnight = WorkSchedule(enabled: true, workStart: 22 * 60, workEnd: 6 * 60, workDays: [])
        let lateNight = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 23, minute: 0))!
        check(!overnight.isOutsideSchedule(at: lateNight, calendar: cal), "Overnight 23:00 must be inside shift")
        check(overnight.isOutsideSchedule(at: mondayNoon, calendar: cal), "Overnight 12:00 must be outside shift")

        let disabled = WorkSchedule(enabled: false, workStart: 8 * 60, workEnd: 18 * 60, workDays: [2])
        check(!disabled.isOutsideSchedule(at: saturdayNoon, calendar: cal), "Disabled schedule must never report outside")

        // Boundary minutes & empty workDays
        let mondayStart = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 8, minute: 0))!
        let mondayBeforeEnd = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 17, minute: 59))!
        let mondayEnd = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 18, minute: 0))!
        let mondayAfterEnd = cal.date(from: DateComponents(year: 2026, month: 5, day: 4, hour: 18, minute: 1))!
        check(!schedule.isOutsideSchedule(at: mondayStart, calendar: cal), "Exact workStart (08:00) must be inside schedule")
        check(!schedule.isOutsideSchedule(at: mondayBeforeEnd, calendar: cal), "17:59 must be inside schedule")
        check(!schedule.isOutsideSchedule(at: mondayEnd, calendar: cal), "Exact workEnd (18:00) is inclusive inside schedule")
        check(schedule.isOutsideSchedule(at: mondayAfterEnd, calendar: cal), "18:01 must be outside schedule")

        let allDays = WorkSchedule(enabled: true, workStart: 8 * 60, workEnd: 18 * 60, workDays: [])
        check(!allDays.isOutsideSchedule(at: saturdayNoon, calendar: cal), "Empty workDays must treat Saturday noon as inside hours")
        check(allDays.isOutsideSchedule(at: mondayNight, calendar: cal), "Empty workDays must still enforce hour bounds")

        check(schedule.isGuardArmed(awayMode: true, hasPassword: true, isOwnerUnlocked: true, at: mondayNoon, calendar: cal), "Manual awayMode must always arm guard")
        check(!schedule.isGuardArmed(awayMode: false, hasPassword: true, isOwnerUnlocked: true, at: mondayNight, calendar: cal), "Unlocked owner with password must disarm guard")
        check(schedule.isGuardArmed(awayMode: false, hasPassword: true, isOwnerUnlocked: false, at: mondayNight, calendar: cal), "Locked owner outside schedule must arm guard")
        check(schedule.isGuardArmed(awayMode: false, hasPassword: false, isOwnerUnlocked: true, at: mondayNight, calendar: cal), "Without password, off-hours schedule must still arm guard")

        let physicalUnlock = Event(ts: "2026-05-04 22:00:00", kind: "physical", msg: "unlock", alert: true, crit: true, offhours: true, h: "ph1", data: ["subtype": "screen_unlock"])
        check(physicalUnlock.category == .access && physicalUnlock.isAwayEvent, "Physical event must map to .access and isAwayEvent")
        check(humanizeEvent(physicalUnlock) == "Tela desbloqueada durante ausência", "Physical screen_unlock must humanize cleanly")

        let ev = Event(
            ts: "2026-05-01 23:00:00",
            kind: "tunel",
            msg: "TUNEL/VPN RODANDO: tailscaled",
            alert: true,
            h: "abc",
            data: ["proc": "tailscaled"]
        )
        check(humanizeEvent(ev) == "Túnel ou VPN ativo", "humanizeEvent should match tunel")
        check(eventSubtitle(ev) == "Processo: tailscaled", "eventSubtitle should format structured metadata")
        check(ignorableProcess(for: ev) == "tailscaled", "ignorableProcess should extract proc")

        let hostsEdit = Event(ts: "2026-05-01 23:00:00", kind: "persist", msg: "/etc/hosts MUDOU", alert: true, h: "p1", data: ["subtype": "hosts"])
        check(humanizeEvent(hostsEdit) == "Arquivo /etc/hosts alterado", "/etc/hosts edit must be classified accurately")

        let selfDescJSON = #"{"ts":"2026-05-01 23:00:00","kind":"custom_detector","msg":"raw msg","alert":true,"crit":true,"h":"sd1","title":"Título próprio","summary":"Resumo limpo","guidance":"Ação sugerida","category":"network","risk":88,"reasons":["Sem assinatura"]}"#
        if let sd = try? JSONDecoder().decode(Event.self, from: Data(selfDescJSON.utf8)) {
            check(sd.humanTitle == "Título próprio", "Self-describing title must take precedence")
            check(sd.cleanSubtitle == "Resumo limpo", "Self-describing summary must take precedence")
            check(sd.effectiveGuidance == "Ação sugerida", "Self-describing guidance must take precedence")
            check(sd.category == .network, "Self-describing category must map")
            check(sd.risk == 88 && sd.reasons?.count == 1, "Risk score and reasons must decode")
        } else {
            check(false, "Self-describing Event JSON must decode")
        }
    }

    private static func testLocalizationSwitching() throws {
        defer { L10n.set(.pt) }

        L10n.set(.en)
        check(!L10n.isPortuguese, "EN setting must resolve to English")
        check(Page.resumo.displayName == "Summary", "Page displayName must localize to EN")
        check(Page.config.displayName == "Settings", "Settings displayName must localize to EN")
        check(TrustTier.apple.defaultLabel == "Apple (system)", "TrustTier label must localize to EN")
        check(NetworkDirection.listening.displayName == "Listening", "NetworkDirection must localize to EN")
        check(formatShortDay("2026-05-01") == "05/01", "EN short day must format as MM/dd")
        let unlockEv = Event(ts: "2026-05-04 22:00:00", kind: "physical", msg: "unlock", alert: true, crit: true, offhours: true, h: "en1", data: ["subtype": "screen_unlock"])
        check(humanizeEvent(unlockEv) == "Screen unlocked while away", "humanizeEvent must localize to EN")
        check(unlockEv.severityLabel == "Critical", "severityLabel must localize to EN")
        let (_, enReasons) = scoreRisk(base: 40, trust: BinaryTrust(path: "/tmp/x", tier: .unsigned), away: true)
        check(enReasons.contains("Unsigned binary"), "scoreRisk reasons must localize to EN")
        let recent = Formatters.timestamp.string(from: Date())
        check(formatRelativeTime(recent) == "now", "formatRelativeTime must return 'now' in EN")

        L10n.set(.pt)
        check(L10n.isPortuguese, "PT setting must resolve to Portuguese")
        check(Page.resumo.displayName == "Resumo", "Page displayName must localize to PT")
        check(humanizeEvent(unlockEv) == "Tela desbloqueada durante ausência", "humanizeEvent must localize to PT")
        check(formatShortDay("2026-05-01") == "01/05", "PT short day must format as dd/MM")
        check(formatRelativeTime(recent) == "agora", "formatRelativeTime must return 'agora' in PT")
    }

    private static func testHashChainAndCompatibility() throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        // Canonical JSON must match Python `json.dumps(obj, sort_keys=True)` format.
        let sample: [String: Any] = ["b": "ação", "a": 1, "c": true, "d": 2.5]
        let canonical = HashChain.canonicalJSON(sample)
        check(canonical == #"{"a": 1, "b": "a\u00e7\u00e3o", "c": true, "d": 2.5}"#, "canonicalJSON must match Python ASCII sort_keys output, got: \(canonical)")

        let jsonl = tmpDir.appendingPathComponent("sentinel.jsonl")
        let log = tmpDir.appendingPathComponent("sentinel.log")

        let logger1 = HashChainLogger(jsonlURL: jsonl, logURL: log)
        logger1.append(msg: "evento 1", alert: false, kind: "info")
        let ev2 = logger1.append(msg: "evento 2 com acentuação", alert: true, kind: "listener", data: ["port": "8080"], crit: true, offhours: true)
        check(ev2.isOffhours, "HashChainLogger must preserve offhours flag on returned Event")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: jsonl.path),
           let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue {
            check((perms & 0o777) == 0o600, "sentinel.jsonl must keep 0600 permissions, got \(String(perms, radix: 8))")
        }

        // Restart continuity: second logger instance must resume from last head hash.
        let logger2 = HashChainLogger(jsonlURL: jsonl, logURL: log)
        check(logger2.headHash == logger1.headHash, "Restarted HashChainLogger must recover head hash")
        logger2.append(msg: "evento 3", alert: false, kind: "info")

        let ok = HashChain.verify(at: jsonl)
        check(ok.isValid && ok.totalRecords == 3 && ok.brokenLine == 0, "Valid chain must pass verification")
        let (okLine, okCode) = HashChain.formatCLI(ok)
        check(okLine == "OK 3 0" && okCode == 0, "CLI format for valid chain must be OK 3 0")

        // Tamper line 2 and confirm detection.
        let raw = try String(contentsOf: jsonl, encoding: .utf8)
        let tampered = raw.replacingOccurrences(of: "evento 2", with: "evento X")
        try tampered.write(to: jsonl, atomically: true, encoding: .utf8)
        let bad = HashChain.verify(at: jsonl)
        check(!bad.isValid && bad.brokenLine == 2, "Tampered line 2 must be detected")
        let (badLine, badCode) = HashChain.formatCLI(bad)
        check(badLine == "BAD 2 2" && badCode == 1, "CLI format for tampered chain must be BAD 2 2")

        // Missing file edge case
        let missingURL = tmpDir.appendingPathComponent("does-not-exist.jsonl")
        let missing = HashChain.verify(at: missingURL)
        let (missLine, missCode) = HashChain.formatCLI(missing)
        check(!missing.isValid && missLine == "ERR file not found" && missCode == 2, "Missing file must return ERR file not found (exit 2), got: \(missLine) (\(missCode))")

        // Empty file edge case
        let emptyURL = tmpDir.appendingPathComponent("empty.jsonl")
        try Data().write(to: emptyURL)
        let empty = HashChain.verify(at: emptyURL)
        let (emptyLine, emptyCode) = HashChain.formatCLI(empty)
        check(empty.isValid && empty.totalRecords == 0 && emptyLine == "OK 0 0" && emptyCode == 0, "Empty file must return OK 0 0 (exit 0)")

        // Invalid JSON line edge case
        let invalidURL = tmpDir.appendingPathComponent("invalid.jsonl")
        try "{not-json}\n".write(to: invalidURL, atomically: true, encoding: .utf8)
        let invalid = HashChain.verify(at: invalidURL)
        let (invLine, invCode) = HashChain.formatCLI(invalid)
        check(!invalid.isValid && invalid.brokenLine == 1 && invLine == "BAD 1 1" && invCode == 1, "Invalid JSON must return BAD 1 1 (exit 1), got: \(invLine)")

        // Legacy reset edge case (prev == genesisHash on record 2)
        let resetURL = tmpDir.appendingPathComponent("reset.jsonl")
        let resetLog = tmpDir.appendingPathComponent("reset.log")
        let rLogger1 = HashChainLogger(jsonlURL: resetURL, logURL: resetLog)
        rLogger1.append(msg: "first", alert: false, kind: "info")
        let r2Body: [String: Any] = [
            "ts": "2026-05-01 23:00:00",
            "kind": "info",
            "alert": false,
            "crit": false,
            "offhours": false,
            "msg": "legacy reset",
            "data": [String: String](),
            "prev": HashChain.genesisHash,
        ]
        var r2 = r2Body
        r2["h"] = HashChain.computeHash(prevHash: HashChain.genesisHash, recordWithoutH: r2Body)
        let r2Data = try JSONSerialization.data(withJSONObject: r2, options: [.sortedKeys])
        let r2Line = String(data: r2Data, encoding: .utf8)! + "\n"
        let existingReset = try String(contentsOf: resetURL, encoding: .utf8)
        try (existingReset + r2Line).write(to: resetURL, atomically: true, encoding: .utf8)
        let strictReset = HashChain.verify(at: resetURL, allowLegacyResets: false)
        let (strictLine, strictCode) = HashChain.formatCLI(strictReset)
        check(!strictReset.isValid && strictLine == "BAD 2 2" && strictCode == 1, "Legacy reset must fail when disallowed, got: \(strictLine)")
        let allowedReset = HashChain.verify(at: resetURL, allowLegacyResets: true)
        let (allowedLine, allowedCode) = HashChain.formatCLI(allowedReset)
        check(allowedReset.isValid && allowedLine == "OK 2 1" && allowedCode == 0, "Legacy reset must pass when allowed, got: \(allowedLine)")

        // Log rotation preserving 0600 and resetting headHash
        let rotDir = tmpDir.appendingPathComponent("rot")
        try FileManager.default.createDirectory(at: rotDir, withIntermediateDirectories: true)
        let rotJsonl = rotDir.appendingPathComponent("sentinel.jsonl")
        let rotLog = rotDir.appendingPathComponent("sentinel.log")
        let rotLogger = HashChainLogger(jsonlURL: rotJsonl, logURL: rotLog)
        rotLogger.append(msg: "rotation payload longer than ten bytes", alert: true, kind: "info")
        let archiveName = rotLogger.rotateIfNeeded(baseDir: rotDir, maxBytes: 10)
        check(archiveName != nil, "rotateIfNeeded must rotate when file exceeds maxBytes")
        check(rotLogger.headHash == HashChain.genesisHash, "Rotation must reset headHash to genesisHash")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: rotJsonl.path),
           let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue {
            check((perms & 0o777) == 0o600, "Rotated empty sentinel.jsonl must keep 0600 permissions")
        }
        if let archiveName {
            let gzPath = rotDir.appendingPathComponent("arquivo/\(archiveName)/sentinel.jsonl.gz").path
            check(FileManager.default.fileExists(atPath: gzPath), "Gzipped archive must exist after rotation")
            if let gzAttrs = try? FileManager.default.attributesOfItem(atPath: gzPath),
               let gzPerms = (gzAttrs[.posixPermissions] as? NSNumber)?.intValue {
                check((gzPerms & 0o777) == 0o600, "Archived .gz file must keep 0600 permissions")
            }
        }
    }

    private static func testTrustInspectorAndRiskScoring() throws {
        check(cleanSigningAuthority("Developer ID Application: Acme Corp (AB12CD34EF)") == "Acme Corp", "cleanSigningAuthority must strip prefix and team ID")
        check(isSuspiciousLocation("/tmp/dropper"), "/tmp must be flagged suspicious")
        check(isSuspiciousLocation("/Users/test/Downloads/evil"), "Downloads must be flagged suspicious")
        check(!isSuspiciousLocation("/usr/bin/ssh"), "/usr/bin must not be flagged suspicious")

        // Verify real Apple system binary via native Security.framework (no subprocess!).
        let inspector = TrustInspector(trustedTeams: ["TEAM999"], trustedPaths: ["/opt/custom/bin"])
        let lsTrust = inspector.inspectPath("/bin/ls")
        check(lsTrust.tier == .apple, "Native Security.framework must classify /bin/ls as .apple, got: \(lsTrust.tier)")

        let myExe = resolvePIDExecutable(getpid())
        check(!myExe.isEmpty, "libproc resolvePIDExecutable must resolve current test process path")

        let devTrust = BinaryTrust(path: "/Applications/Foo.app/Contents/MacOS/Foo", tier: .developer, teamID: "TEAM999", signer: "Acme")
        check(inspector.isUserTrusted(devTrust), "Trusted Team ID must match")
        check(inspector.isUserTrusted(BinaryTrust(path: "/opt/custom/bin", tier: .unsigned)), "Trusted path must match")

        // Plist executable extraction.
        let tmpPlist = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).plist")
        let plistDict: [String: Any] = ["Label": "com.example.test", "ProgramArguments": ["/usr/local/bin/helper", "--flag"]]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plistDict, format: .xml, options: 0)
        try plistData.write(to: tmpPlist)
        defer { try? FileManager.default.removeItem(at: tmpPlist) }
        check(extractPlistExecutable(tmpPlist.path) == "/usr/local/bin/helper", "extractPlistExecutable must parse ProgramArguments[0]")

        // Program key & missing file edge cases
        let tmpProgPlist = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).plist")
        let progDict: [String: Any] = ["Label": "com.example.prog", "Program": "/opt/custom/daemon"]
        try PropertyListSerialization.data(fromPropertyList: progDict, format: .xml, options: 0).write(to: tmpProgPlist)
        defer { try? FileManager.default.removeItem(at: tmpProgPlist) }
        check(extractPlistExecutable(tmpProgPlist.path) == "/opt/custom/daemon", "extractPlistExecutable must parse Program key")
        check(extractPlistExecutable("/nonexistent/sentinel/missing.plist") == "", "Missing plist must return empty string")
        check(inspector.inspectPath("/nonexistent/sentinel/binary").tier == .unknown, "Nonexistent binary must return .unknown")

        // Risk scoring + IncidentCorrelator.
        let unsigned = BinaryTrust(path: "/tmp/implant", tier: .unsigned)
        let (risk, reasons) = scoreRisk(base: 30, trust: unsigned, remotePort: true, tempLocation: true, correlatedWith: "Persistência")
        check(risk == 100 && reasons.count == 4, "High-risk unsigned payload in /tmp on remote port must clamp to 100 with 4 reasons")

        let (inHoursScore, _) = scoreRisk(base: 40, trust: nil, away: false)
        let (awayScore, awayReasons) = scoreRisk(base: 40, trust: nil, away: true)
        check(awayScore == inHoursScore + 15 && !awayReasons.isEmpty, "Away boost must add +15 with reason")

        // Homebrew / package-manager ad-hoc binaries get mild penalty (+5).
        check(isPackageManagerPath("/opt/homebrew/bin/python3"), "Homebrew path must be recognized as package manager")
        let brewPy = BinaryTrust(path: "/opt/homebrew/bin/python3", tier: .adhoc)
        let (brewScore, _) = scoreRisk(base: 35, trust: brewPy)
        check(brewScore == 40, "Homebrew ad-hoc penalty must be +5 (35+5=40), got \(brewScore)")

        // Developer ID LaunchAgent must be Aviso (< critical), while unsigned /tmp LaunchAgent must be Crítico.
        let devAgent = BinaryTrust(path: "/Applications/Acme.app/Contents/MacOS/Agent", tier: .developer, teamID: "AB12CD34EF", signer: "Acme")
        let (devAgentScore, _) = scoreRisk(base: 40, trust: devAgent)
        check(devAgentScore >= RiskThreshold.warning && devAgentScore < RiskThreshold.critical, "Developer ID LaunchAgent must score as Aviso, got \(devAgentScore)")
        let (tmpUnsignedScore, _) = scoreRisk(base: 40, trust: unsigned, tempLocation: true)
        check(tmpUnsignedScore >= RiskThreshold.critical, "Unsigned /tmp LaunchAgent must score as Crítico, got \(tmpUnsignedScore)")

        // Outbound inspection rules: ignore standard web ports for shells/scripts, flag raw net tools and non-web shells.
        check(!SecurityEngine.shouldInspectOutbound(procBase: "python3", remotePort: "443", trust: brewPy, isUserTrusted: false).inspect, "Homebrew python3 over 443 must not alert")
        check(!SecurityEngine.shouldInspectOutbound(procBase: "sh", remotePort: "443", trust: BinaryTrust(path: "/bin/sh", tier: .apple), isUserTrusted: false).inspect, "System sh over 443 must not alert")
        check(SecurityEngine.shouldInspectOutbound(procBase: "sh", remotePort: "4444", trust: BinaryTrust(path: "/bin/sh", tier: .apple), isUserTrusted: false).inspect, "sh over 4444 must alert")
        check(SecurityEngine.shouldInspectOutbound(procBase: "nc", remotePort: "443", trust: BinaryTrust(path: "/usr/bin/nc", tier: .apple), isUserTrusted: false).inspect, "nc even over 443 must alert")

        // Reverse-tunnel watch list must exclude normal VPN clients.
        check(!SecurityEngine.tunnelProcs.contains("ovpnagent"), "ovpnagent must not be in reverse tunnel list")
        check(!SecurityEngine.tunnelProcs.contains("openvpn"), "openvpn must not be in reverse tunnel list")
        check(SecurityEngine.tunnelProcs.contains("ngrok") && SecurityEngine.tunnelProcs.contains("cloudflared"), "ngrok and cloudflared must stay in reverse tunnel list")

        let correlator = IncidentCorrelator(windowSeconds: 600)
        check(correlator.recordAndCorrelate(kind: "persist", title: "Novo plist", now: 100) == "", "First signal has no correlation")
        check(correlator.recordAndCorrelate(kind: "listener", title: "Nova porta", now: 150) == "Novo plist", "Different signal within window must correlate")
        check(correlator.recordAndCorrelate(kind: "tunel", title: "Túnel", now: 900) == "", "Expired window must not correlate")

        // Config tamper classification
        check(SecurityEngine.classifyConfigChange(previousHash: "", currentHash: "abc") == .none, "Initial config creation must not trigger tamper")
        check(SecurityEngine.classifyConfigChange(previousHash: "abc", currentHash: "abc") == .none, "Unchanged config hash must not trigger tamper")
        check(SecurityEngine.classifyConfigChange(previousHash: "abc", currentHash: "def") == .configModified, "Changed config hash must report configModified")
        check(SecurityEngine.classifyConfigChange(previousHash: "abc", currentHash: "") == .configDeleted, "Missing config hash must report configDeleted")

        let tamperEv = Event(ts: "2026-05-01 23:00:00", kind: "tamper", msg: "config.json alterado", alert: true, crit: true, h: "tm1", data: ["subtype": "config_modified"])
        check(tamperEv.category == .system, "tamper event must map to .system category")
        check(humanizeEvent(tamperEv) == "Arquivo config.json alterado externamente", "tamper config_modified must humanize in PT")
        L10n.set(.en)
        check(humanizeEvent(tamperEv) == "Sentinel config.json modified externally", "tamper config_modified must humanize in EN")
        L10n.set(.pt)
    }

    private static func testSystemProbesAndParsers() {
        let sampleLsof = """
        COMMAND     PID  USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
        Control\\x20Center 412 renan   12u  IPv4 0x1234      0t0  TCP *:7000 (LISTEN)
        node        888  renan   21u  IPv4 0x5678      0t0  TCP 127.0.0.1:3000 (LISTEN)
        sshd        901  root     3u  IPv6 0x9999      0t0  TCP *:22 (LISTEN)
        sshd        902  root     4u  IPv4 0xaaaa      0t0  TCP 192.168.1.10:22->192.168.1.50:54321 (ESTABLISHED)
        curl        950  renan    5u  IPv4 0xbbbb      0t0  TCP 192.168.1.10:51234->93.184.216.34:443 (ESTABLISHED)
        """
        let snap = SystemProbes.parseLsofTCP(sampleLsof)
        check(snap.listeners.count == 2, "Only non-loopback listeners should be in public listeners, got \(snap.listeners.count)")
        check(snap.listeners["7000"]?.proc == "Control Center", "Escaped spaces in process name must decode")
        check(snap.listeners["22"]?.proc == "sshd", "IPv6 wildcard listener must parse")
        check(snap.listeners["3000"] == nil, "Loopback listener must be excluded from public listeners")
        check(snap.connections.count == 2, "Both established non-loopback connections must parse")

        let inbound = snap.connections[TCPConnectionKey(proc: "sshd", remoteIP: "192.168.1.50", remotePort: "54321", direction: "ENTRADA")]
        check(inbound != nil, "Connection to public port 22 must be tagged ENTRADA")
        let outbound = snap.connections[TCPConnectionKey(proc: "curl", remoteIP: "93.184.216.34", remotePort: "443", direction: "SAIDA")]
        check(outbound != nil, "Outbound connection must be tagged SAIDA")
        check(snap.allEntries.count == 5, "Live network entries must include loopback listeners too")

        // IPv6 brackets, empty input, and header-only input edge cases
        let ipv6Lsof = """
        COMMAND     PID  USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
        node        501  renan   12u  IPv6 0x1111      0t0  TCP [::1]:8080 (LISTEN)
        curl        502  renan   13u  IPv6 0x2222      0t0  TCP [2001:db8::1]:54321->[2606:4700::1]:443 (ESTABLISHED)
        """
        let v6Snap = SystemProbes.parseLsofTCP(ipv6Lsof)
        check(v6Snap.listeners.isEmpty, "IPv6 loopback listener [::1]:8080 must be excluded from public listeners")
        check(v6Snap.allEntries.count == 2, "IPv6 loopback listener and outbound connection must be in allEntries")
        let v6Out = v6Snap.connections[TCPConnectionKey(proc: "curl", remoteIP: "2606:4700::1", remotePort: "443", direction: "SAIDA")]
        check(v6Out != nil, "IPv6 outbound connection must strip brackets and extract remoteIP/remotePort")

        let emptySnap = SystemProbes.parseLsofTCP("")
        check(emptySnap.listeners.isEmpty && emptySnap.connections.isEmpty && emptySnap.allEntries.isEmpty, "Empty input must yield empty TCPSnapshot")
        let headerSnap = SystemProbes.parseLsofTCP("COMMAND PID USER FD TYPE DEVICE SIZE/OFF NODE NAME\n")
        check(headerSnap.listeners.isEmpty && headerSnap.connections.isEmpty && headerSnap.allEntries.isEmpty, "Header-only input must yield empty TCPSnapshot")

        let posture = SystemProbes.parseSecurityPosture(
            fvRaw: "FileVault is On.",
            sipRaw: "System Integrity Protection status: enabled.",
            gkRaw: "assessments enabled"
        )
        check(posture.filevault == true && posture.sip == true && posture.gatekeeper == true, "Posture parser must parse enabled states")

        // Ensure native utmpx, sysctlbyname, and libproc calls run cleanly without errors.
        _ = SystemProbes.listActiveLogins()
        _ = SystemProbes.listRunningTunnels(matching: ["__nonexistent_sentinel_proc__"])
        check(SystemProbes.getBootDate() != nil, "Native sysctlbyname kern.boottime must return a valid date")
        check(!SystemProbes.getBootSessionUUID().isEmpty, "Native sysctlbyname kern.bootsessionuuid must return non-empty UUID")
    }

    private static func testWatcherParsers() {
        let stripped = AuthStreamWatcher.stripTimestampPrefix("2026-05-01 23:01:02.123456 Df sshd[123]: Accepted publickey for alice from 10.0.0.5 port 52123")
        check(stripped.hasPrefix("Df sshd"), "stripTimestampPrefix must strip unified log timestamp")
        check(AuthStreamWatcher.extractActor(from: stripped) == "alice de 10.0.0.5", "extractActor must parse user and IP")
        check(AuthStreamWatcher.extractActor(from: "no match here") == "origem oculta pelo macOS", "extractActor must return fallback")
    }

    private static func testDataLoaderSummary() throws {
        let critJSON = #"{"ts":"2026-05-01 23:00:00","kind":"tunel","msg":"TUNEL","alert":true,"crit":true,"h":"h-crit"}"#
        let warnJSON = #"{"ts":"2026-05-01 23:05:00","kind":"listener","msg":"LISTENER","alert":true,"crit":false,"h":"h-warn"}"#
        let ackJSON = #"{"ts":"2026-05-01 23:10:00","kind":"ack","msg":"confirmado","alert":false,"crit":false,"h":"h-ack","data":{"ack_of":"h-crit"}}"#

        let decoder = JSONDecoder()
        let critEv = try decoder.decode(Event.self, from: Data(critJSON.utf8))
        let warnEv = try decoder.decode(Event.self, from: Data(warnJSON.utf8))
        let ackEv = try decoder.decode(Event.self, from: Data(ackJSON.utf8))

        let summary = DataLoader.computeSummary(
            events: [critEv, warnEv, ackEv],
            hidden: [],
            ackDate: nil
        )
        check(summary.unackedAlertCount == 1, "Individually acked critical event must be excluded from unackedAlertCount")
        check(!summary.hasUnackedCritical, "Individually acked critical event must clear hasUnackedCritical")
        check(summary.hasUnackedWarning, "Unacked warning must keep hasUnackedWarning true")

        check(DataLoader.afterClear("2026-05-01 23:05:00", clearedTs: "2026-05-01 23:00:00"), "Newer event must pass afterClear")
        check(!DataLoader.afterClear("2026-05-01 22:55:00", clearedTs: "2026-05-01 23:00:00"), "Older event must be filtered by afterClear")
        check(isPrivilegedCancel("execution error: Cancelado pelo usuário. (-128)"), "Localized cancel must match")

        // Legacy noisy events must be hidden from the panel without mutating sentinel.jsonl.
        let legacyLan = Event(ts: "2026-12-21 10:00:00", kind: "lan", msg: "NOVO DISPOSITIVO", alert: true, h: "l1")
        let legacyClock = Event(ts: "2026-12-21 10:00:00", kind: "clock", msg: "RELOGIO SALTOU", alert: true, crit: true, h: "l2")
        let legacyVPN = Event(ts: "2026-12-21 10:00:00", kind: "tunel", msg: "TUNEL/VPN RODANDO: ovpnagent", alert: true, crit: true, h: "l3", data: ["proc": "ovpnagent"])
        let realTunnel = Event(ts: "2026-12-21 10:00:00", kind: "tunel", msg: "TUNEL REVERSO: ngrok", alert: true, crit: false, h: "l4", data: ["proc": "ngrok"])
        let realPersist = Event(ts: "2026-12-21 10:00:00", kind: "persist", msg: "PERSISTENCIA NOVA", alert: true, crit: true, h: "l5")
        check(!DataLoader.isRelevantForPanel(legacyLan), "Legacy lan event must be filtered")
        check(!DataLoader.isRelevantForPanel(legacyClock), "Legacy clock event must be filtered")
        check(!DataLoader.isRelevantForPanel(legacyVPN), "Legacy ovpnagent VPN event must be filtered")
        check(DataLoader.isRelevantForPanel(realTunnel), "Reverse tunnel ngrok event must stay visible")
        check(DataLoader.isRelevantForPanel(realPersist), "Persistence alert must stay visible")
    }
}
