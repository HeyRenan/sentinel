import Foundation

enum DataLoader {
    static let legacyIgnoredKinds: Set<String> = [
        "lan", "clock", "clock_ok", "listener_ok", "wifi", "watch_host",
        "boot", "file_open", "app_launch", "wake", "unlock", "lock_screen",
    ]
    static let legacyVPNProcs: Set<String> = [
        "openvpn", "ovpnagent", "pritunl", "wireguard-go",
    ]

    nonisolated static func isRelevantForPanel(_ event: Event) -> Bool {
        if legacyIgnoredKinds.contains(event.kind) {
            return false
        }
        if event.kind == "tunel" {
            let proc = (event.data?["proc"] ?? "").lowercased()
            let lowMsg = event.msg.lowercased()
            if legacyVPNProcs.contains(proc) || legacyVPNProcs.contains(where: { lowMsg.contains($0) }) {
                return false
            }
        }
        if event.kind == "info" && event.msg.hasPrefix("modo seguranca") {
            return false
        }
        return true
    }

    nonisolated static func afterClear(_ ts: String, clearedTs: String) -> Bool {
        guard !clearedTs.isEmpty else { return true }
        let normalized = ts.count == 16 ? ts + ":59" : ts
        return normalized > clearedTs
    }

    nonisolated static func loadInitialEvents(from jsonlFile: URL, clearedTs: String, limit: Int = 400) -> [Event] {
        guard let text = readTailUTF8(url: jsonlFile) else { return [] }
        let decoder = JSONDecoder()
        return text.split(separator: "\n").suffix(limit).compactMap { line in
            guard let data = line.data(using: .utf8) else { return nil }
            return try? decoder.decode(Event.self, from: data)
        }.filter { afterClear($0.ts, clearedTs: clearedTs) && isRelevantForPanel($0) }
    }

    nonisolated static func loadEvidenceIndex(in evidenceDir: URL) -> [EvidenceEntry] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: evidenceDir,
            includingPropertiesForKeys: nil
        ) else {
            return []
        }
        return files.compactMap { url -> EvidenceEntry? in
            guard url.pathExtension == "txt" else { return nil }
            let name = url.lastPathComponent
            guard name.count >= 15,
                  let parsed = Formatters.compactStamp.date(from: String(name.prefix(15))) else {
                return nil
            }
            return EvidenceEntry(ts: parsed, url: url)
        }
    }

    nonisolated static func computeSummary(
        events: [Event],
        hidden: Set<String>,
        ackDate: Date?
    ) -> StatusSummary {
        let sorted = events.sorted { $0.ts > $1.ts }
        let visible = sorted.filter { !hidden.contains($0.id) }
        let away = visible.filter(\.isAwayEvent)
        let hiddenList = sorted.filter { hidden.contains($0.id) }
        let acked = Set(events.filter { $0.kind == "ack" }.compactMap { $0.data?["ack_of"] })

        var unackedAlerts = 0
        var hasCrit = false
        var hasWarn = false
        for event in visible {
            if let digest = event.h, acked.contains(digest) {
                continue
            }
            if let ackDate, let eventDate = Formatters.timestamp.date(from: event.ts), eventDate <= ackDate {
                continue
            }
            if event.isAlert {
                unackedAlerts += 1
            }
            if event.isCrit {
                hasCrit = true
            } else if event.isAlert {
                hasWarn = true
            }
        }

        return StatusSummary(
            allEvents: sorted,
            visibleEvents: visible,
            awayEvents: away,
            recentAlerts: Array(visible.filter(\.isAlert).prefix(5)),
            hiddenEvents: hiddenList,
            ackedHashes: acked,
            unackedAlertCount: unackedAlerts,
            hasUnackedCritical: hasCrit,
            hasUnackedWarning: hasWarn
        )
    }
}
