import Foundation

struct DataPaths: Sendable {
    let home: URL
    let runtimeDir: URL
    let dataDir: URL

    init(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        dataDirOverride: String? = ProcessInfo.processInfo.environment["SENTINEL_DATA_DIR"]
    ) {
        self.home = home
        self.runtimeDir = home.appendingPathComponent("Library/Application Support/Sentinel")
        let trimmed = (dataDirOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.dataDir = trimmed.isEmpty
            ? runtimeDir.appendingPathComponent("data")
            : URL(fileURLWithPath: trimmed)
    }

    var jsonlFile: URL { dataDir.appendingPathComponent("sentinel.jsonl") }
    var logFile: URL { dataDir.appendingPathComponent("sentinel.log") }
    var configFile: URL { dataDir.appendingPathComponent("config.json") }
    var panelClearedFile: URL { dataDir.appendingPathComponent("panel_cleared.txt") }
    var ackTsFile: URL { dataDir.appendingPathComponent("ack_ts.txt") }
    var evidenceDir: URL { dataDir.appendingPathComponent("evidencias") }
    var authFile: URL { dataDir.appendingPathComponent("panel.auth") }
    var hiddenFile: URL { dataDir.appendingPathComponent("hidden.json") }
    var bootMarkerFile: URL { dataDir.appendingPathComponent(".boot-alertado") }
}
