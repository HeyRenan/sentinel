import CryptoKit
import Darwin
import Foundation

enum HashChain {
    static let genesisHash = String(repeating: "0", count: 64)

    struct VerificationResult: Sendable, Equatable {
        let isValid: Bool
        let totalRecords: Int
        let brokenLine: Int
        let legacyResets: Int
        let error: String
    }

    /// Deterministic canonical JSON serializer (`sort_keys`, ASCII-escaped) for reproducible SHA-256 hash chaining.
    static func canonicalJSON(_ value: Any) -> String {
        switch value {
        case is NSNull:
            return "null"
        case let num as NSNumber:
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            if CFNumberIsFloatType(num) {
                let d = num.doubleValue
                if d.isFinite {
                    return String(d)
                }
                return encodeJSONStringASCII(String(d))
            }
            return String(num.int64Value)
        case let str as String:
            return encodeJSONStringASCII(str)
        case let arr as [Any]:
            return "[" + arr.map { canonicalJSON($0) }.joined(separator: ", ") + "]"
        case let dict as [String: Any]:
            let keys = dict.keys.sorted()
            let pairs = keys.map { key in
                "\(encodeJSONStringASCII(key)): \(canonicalJSON(dict[key] ?? NSNull()))"
            }
            return "{" + pairs.joined(separator: ", ") + "}"
        default:
            return encodeJSONStringASCII(String(describing: value))
        }
    }

    private static func encodeJSONStringASCII(_ text: String) -> String {
        var out = "\""
        out.reserveCapacity(text.count + 2)
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x08: out += "\\b"
            case 0x0C: out += "\\f"
            case 0x0A: out += "\\n"
            case 0x0D: out += "\\r"
            case 0x09: out += "\\t"
            case 0x00..<0x20:
                out += String(format: "\\u%04x", scalar.value)
            case 0x20..<0x7F:
                out.unicodeScalars.append(scalar)
            default:
                if scalar.value <= 0xFFFF {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    let v = scalar.value - 0x10000
                    let high = 0xD800 + (v >> 10)
                    let low = 0xDC00 + (v & 0x3FF)
                    out += String(format: "\\u%04x\\u%04x", high, low)
                }
            }
        }
        out += "\""
        return out
    }

    static func computeHash(prevHash: String, recordWithoutH: [String: Any]) -> String {
        let payload = prevHash + canonicalJSON(recordWithoutH)
        let digest = SHA256.hash(data: Data(payload.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func readLastHash(from jsonlURL: URL) -> String {
        guard let text = readTailUTF8(url: jsonlURL, maxBytes: 128 * 1024) else {
            return genesisHash
        }
        for line in text.split(separator: "\n").reversed().prefix(50) {
            guard let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let h = obj["h"] as? String,
                  h.count == 64 else {
                continue
            }
            return h
        }
        return genesisHash
    }

    static func verify(at jsonlURL: URL, allowLegacyResets: Bool = false) -> VerificationResult {
        guard FileManager.default.fileExists(atPath: jsonlURL.path) else {
            return VerificationResult(isValid: false, totalRecords: 0, brokenLine: 0, legacyResets: 0, error: "file not found")
        }
        guard let text = try? String(contentsOf: jsonlURL, encoding: .utf8) else {
            return VerificationResult(isValid: false, totalRecords: 0, brokenLine: 0, legacyResets: 0, error: "cannot read file")
        }

        var prevHash = genesisHash
        var total = 0
        var legacyResets = 0
        var lineNum = 0

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            lineNum += 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            total += 1
            guard let data = trimmed.data(using: .utf8),
                  var obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return VerificationResult(isValid: false, totalRecords: total, brokenLine: lineNum, legacyResets: legacyResets, error: "invalid json")
            }

            let storedHash = obj.removeValue(forKey: "h") as? String
            let recordPrev = obj["prev"] as? String

            if recordPrev == genesisHash && total > 1 {
                if !allowLegacyResets {
                    return VerificationResult(isValid: false, totalRecords: total, brokenLine: lineNum, legacyResets: legacyResets, error: "unexpected chain reset")
                }
                let legacyCalc = computeHash(prevHash: genesisHash, recordWithoutH: obj)
                if storedHash == legacyCalc {
                    legacyResets += 1
                    prevHash = storedHash ?? genesisHash
                    continue
                }
                return VerificationResult(isValid: false, totalRecords: total, brokenLine: lineNum, legacyResets: legacyResets, error: "broken legacy reset")
            }

            let expected = computeHash(prevHash: prevHash, recordWithoutH: obj)
            if storedHash != expected || recordPrev != prevHash {
                return VerificationResult(isValid: false, totalRecords: total, brokenLine: lineNum, legacyResets: legacyResets, error: "hash mismatch")
            }
            prevHash = storedHash ?? prevHash
        }

        return VerificationResult(isValid: true, totalRecords: total, brokenLine: 0, legacyResets: legacyResets, error: "")
    }

    static func formatCLI(_ result: VerificationResult) -> (line: String, exitCode: Int32) {
        if !result.error.isEmpty && !result.isValid && result.brokenLine == 0 {
            return ("ERR \(result.error)", 2)
        }
        if result.isValid {
            return ("OK \(result.totalRecords) \(result.legacyResets)", 0)
        }
        return ("BAD \(result.totalRecords) \(result.brokenLine)", 1)
    }

    static func isAppendOnly(_ url: URL) -> Bool {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return false }
        let appendFlags = UInt32(SF_APPEND) | UInt32(UF_APPEND)
        return (st.st_flags & appendFlags) != 0
    }
}

/// Thread-safe append-only SHA-256 hash-chain writer with automatic log rotation.
final class HashChainLogger: @unchecked Sendable {
    let jsonlURL: URL
    let logURL: URL
    private let lock = NSLock()
    private var prevHash: String

    init(jsonlURL: URL, logURL: URL) {
        self.jsonlURL = jsonlURL
        self.logURL = logURL
        self.prevHash = HashChain.readLastHash(from: jsonlURL)
    }

    var headHash: String {
        lock.lock()
        defer { lock.unlock() }
        return prevHash
    }

    @discardableResult
    func append(
        msg: String,
        alert: Bool = false,
        kind: String = "info",
        data: [String: String] = [:],
        crit: Bool = false,
        offhours: Bool = false,
        title: String? = nil,
        summary: String? = nil,
        guidance: String? = nil,
        category: String? = nil,
        risk: Int? = nil,
        reasons: [String]? = nil,
        now: Date = Date()
    ) -> Event {
        let ts = Formatters.timestamp.string(from: now)
        let prefix = crit ? "GRAVE: " : ""

        lock.lock()
        defer { lock.unlock() }

        var record: [String: Any] = [
            "ts": ts,
            "kind": kind,
            "alert": alert,
            "crit": crit,
            "offhours": offhours,
            "msg": msg,
            "data": data,
            "prev": prevHash,
        ]
        if let title, !title.isEmpty { record["title"] = title }
        if let summary, !summary.isEmpty { record["summary"] = summary }
        if let guidance, !guidance.isEmpty { record["guidance"] = guidance }
        if let category, !category.isEmpty { record["category"] = category }
        if let risk { record["risk"] = max(0, min(100, risk)) }
        if let reasons, !reasons.isEmpty { record["reasons"] = reasons }

        let hash = HashChain.computeHash(prevHash: prevHash, recordWithoutH: record)
        record["h"] = hash

        if let jsonData = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
           var line = String(data: jsonData, encoding: .utf8) {
            line += "\n"
            if appendUTF8Line(line, to: jsonlURL, permissions: 0o600) {
                prevHash = hash
            }
        }

        if alert || (kind != "conn" && kind != "listener_ok") {
            _ = appendUTF8Line("\(ts) | \(prefix)\(msg)\n", to: logURL, permissions: 0o600)
        }

        return Event(
            ts: ts,
            kind: kind,
            msg: msg,
            alert: alert,
            crit: crit,
            offhours: offhours,
            h: hash,
            data: data.isEmpty ? nil : data,
            title: title,
            summary: summary,
            guidance: guidance,
            categoryKey: category,
            risk: risk,
            reasons: reasons
        )
    }

    func rotateIfNeeded(baseDir: URL, maxBytes: Int64 = 5 * 1024 * 1024) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: jsonlURL.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > maxBytes else {
            return nil
        }
        guard !HashChain.isAppendOnly(jsonlURL), !HashChain.isAppendOnly(logURL) else {
            return nil
        }
        let stamp = Formatters.compactStamp.string(from: Date())
        let archiveDir = baseDir.appendingPathComponent("arquivo/auto-\(stamp)")
        do {
            try FileManager.default.createDirectory(at: archiveDir, withIntermediateDirectories: true)
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: archiveDir.path)
            let targets = [logURL, jsonlURL].filter { FileManager.default.fileExists(atPath: $0.path) }
            // Verify every file compresses cleanly before clearing active logs.
            for src in targets {
                let dst = archiveDir.appendingPathComponent(src.lastPathComponent)
                try FileManager.default.copyItem(at: src, to: dst)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/gzip")
                proc.arguments = ["-f", dst.path]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                try proc.run()
                proc.waitUntilExit()
                let gzURL = dst.appendingPathExtension("gz")
                let gzSize = (try? gzURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                guard proc.terminationStatus == 0, gzSize > 0 else {
                    try? FileManager.default.removeItem(at: archiveDir)
                    return nil
                }
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: gzURL.path)
            }
            for src in targets {
                _ = writePrivateAtomically(Data(), to: src, permissions: 0o600)
            }
            prevHash = HashChain.genesisHash
            return archiveDir.lastPathComponent
        } catch {
            return nil
        }
    }
}

enum StorageRetention {
    static func pruneByAge(directory: URL, keepDays: Int) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let cutoff = Date().addingTimeInterval(-Double(keepDays) * 86_400)
        var dirs: [URL] = []
        for case let url as URL in enumerator {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey]) else { continue }
            if vals.isDirectory == true {
                dirs.append(url)
            } else if let mtime = vals.contentModificationDate, mtime < cutoff {
                try? fm.removeItem(at: url)
            }
        }
        for dir in dirs.reversed() {
            if let contents = try? fm.contentsOfDirectory(atPath: dir.path), contents.isEmpty {
                try? fm.removeItem(at: dir)
            }
        }
    }

    static func pruneByCap(directory: URL, capBytes: Int64) {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey]
        ) else { return }
        var entries: [(date: Date, size: Int64, url: URL)] = []
        var total: Int64 = 0
        for url in items {
            guard let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { continue }
            let size = Int64(vals.fileSize ?? 0)
            let date = vals.contentModificationDate ?? .distantPast
            entries.append((date, size, url))
            total += size
        }
        guard total > capBytes else { return }
        entries.sort { $0.date < $1.date }
        for entry in entries where total > capBytes {
            try? fm.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    static func trimFileIfBig(_ url: URL, maxBytes: Int64 = 2 * 1024 * 1024, keepLines: Int = 500) {
        guard !HashChain.isAppendOnly(url),
              let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.int64Value,
              size > maxBytes,
              let tail = readTailUTF8(url: url, maxBytes: Int(min(maxBytes, 512 * 1024))) else {
            return
        }
        let lines = tail.split(separator: "\n").suffix(keepLines).joined(separator: "\n")
        _ = writePrivateAtomically(Data((lines.isEmpty ? "" : lines + "\n").utf8), to: url, permissions: 0o600)
    }
}
