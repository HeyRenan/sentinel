import Foundation

struct AppConfig: Equatable, Sendable {
    var language: AppLanguage = .auto
    var scheduleEnabled = true
    var workStart = 480
    var workEnd = 1080
    var workDays: [Int] = [2, 3, 4, 5, 6]
    var pollSeconds = 30
    var remotePorts = "22, 5900, 5901, 3389, 4040"
    var notificationsEnabled = true
    var autoLockOnScreenLock = true
    var biometricUnlockEnabled = true
    var ignoredTunnels = ""
    var ignoredListeners = ""
    var trustedTeams: [String] = []
    var trustedPaths: [String] = []
    var onboarded = false

    var schedule: WorkSchedule {
        WorkSchedule(
            enabled: scheduleEnabled,
            workStart: min(1439, max(0, workStart)),
            workEnd: min(1439, max(0, workEnd)),
            workDays: Set(workDays.filter { (1...7).contains($0) })
        )
    }
}

enum ConfigRepository {
    static func parsePorts(_ raw: String) -> [Int] {
        var seen: Set<Int> = []
        var out: [Int] = []
        for token in raw.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }) {
            if let port = Int(token), (1...65535).contains(port), seen.insert(port).inserted {
                out.append(port)
            }
        }
        return out
    }

    static func normalizeWorkDays(_ values: [Int]) -> [Int] {
        let filtered = Set(values.filter { (1...7).contains($0) }).sorted()
        return filtered.isEmpty ? [2, 3, 4, 5, 6] : filtered
    }

    static func load(from configFile: URL) -> AppConfig {
        var config = AppConfig()
        guard let data = try? Data(contentsOf: configFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return config
        }
        if let langRaw = obj["language"] as? String, let lang = AppLanguage(rawValue: langRaw) {
            config.language = lang
        }
        if let v = obj["schedule_enabled"] as? Bool { config.scheduleEnabled = v }
        if let v = obj["work_start"] as? Int { config.workStart = min(1439, max(0, v)) }
        if let v = obj["work_end"] as? Int { config.workEnd = min(1439, max(0, v)) }
        if let arr = obj["work_days"] as? [Int] {
            config.workDays = normalizeWorkDays(arr)
        }
        if let v = obj["poll_seconds"] as? Int { config.pollSeconds = min(300, max(15, v)) }
        if let arr = obj["remote_ports"] as? [Int] { config.remotePorts = arr.map(String.init).joined(separator: ", ") }
        if let v = obj["notifications_enabled"] as? Bool { config.notificationsEnabled = v }
        if let v = obj["auto_lock_on_screen_lock"] as? Bool { config.autoLockOnScreenLock = v }
        if let v = obj["biometric_unlock"] as? Bool { config.biometricUnlockEnabled = v }
        if let arr = obj["ignored_tunnels"] as? [String] { config.ignoredTunnels = arr.joined(separator: ", ") }
        if let arr = obj["ignored_listeners"] as? [String] { config.ignoredListeners = arr.joined(separator: ", ") }
        if let arr = obj["trusted_teams"] as? [String] {
            config.trustedTeams = Array(Set(arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty })).sorted()
        }
        if let arr = obj["trusted_paths"] as? [String] {
            config.trustedPaths = Array(Set(arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        }
        if obj["onboarded"] as? Bool == true { config.onboarded = true }
        return config
    }

    @discardableResult
    static func save(_ config: AppConfig, to configFile: URL) -> Bool {
        var obj: [String: Any] = [:]
        if let data = try? Data(contentsOf: configFile),
           let existing = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            obj = existing
        }
        obj["language"] = config.language.rawValue
        obj["schedule_enabled"] = config.scheduleEnabled
        obj["work_start"] = min(1439, max(0, config.workStart))
        obj["work_end"] = min(1439, max(0, config.workEnd))
        obj["work_days"] = normalizeWorkDays(config.workDays)
        obj["poll_seconds"] = min(300, max(15, config.pollSeconds))
        obj["remote_ports"] = parsePorts(config.remotePorts)
        obj["notifications_enabled"] = config.notificationsEnabled
        obj["auto_lock_on_screen_lock"] = config.autoLockOnScreenLock
        obj["biometric_unlock"] = config.biometricUnlockEnabled
        obj["ignored_tunnels"] = parseCommaList(config.ignoredTunnels)
        obj["ignored_listeners"] = parseCommaList(config.ignoredListeners)
        obj["trusted_teams"] = Array(Set(config.trustedTeams.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty })).sorted()
        obj["trusted_paths"] = Array(Set(config.trustedPaths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        obj["onboarded"] = config.onboarded

        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .prettyPrinted]) else {
            return false
        }
        return writePrivateAtomically(data, to: configFile, permissions: 0o600)
    }
}
