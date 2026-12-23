import CryptoKit
import Darwin
import Foundation

struct TCPListener: Sendable, Equatable {
    let port: String
    let proc: String
    let ip: String
    let pid: Int32
    let user: String
}

struct TCPConnectionKey: Hashable, Sendable {
    let proc: String
    let remoteIP: String
    let remotePort: String
    let direction: String
}

struct TCPConnection: Sendable, Equatable {
    let proc: String
    let pid: Int32
    let user: String
    let localAddr: String
    let remoteIP: String
    let remotePort: String
    let direction: String // "ENTRADA" | "SAIDA"

    var dst: String { "\(remoteIP):\(remotePort)" }
}

struct TCPSnapshot: Sendable {
    let listeners: [String: TCPListener]      // port -> listener
    let connections: [TCPConnectionKey: TCPConnection]
    let allEntries: [RawNetworkEntry]
}

struct RawNetworkEntry: Sendable, Equatable {
    let proc: String
    let pid: Int32
    let user: String
    let localEndpoint: String
    let remoteEndpoint: String
    let port: String
    let direction: NetworkDirection
}

enum NetworkDirection: String, CaseIterable, Identifiable, Sendable {
    case listening = "Escuta"
    case inbound = "Entrada"
    case outbound = "Saída"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .listening: return tr("Listening", pt: "Escuta")
        case .inbound:   return tr("Inbound", pt: "Entrada")
        case .outbound:  return tr("Outbound", pt: "Saída")
        }
    }
}

struct LoginSessionKey: Hashable, Sendable {
    let user: String
    let tty: String
}

struct FastToggles: Sendable, Equatable {
    let ssh: Bool
    let womp: Bool
    let ard: Bool
    let firewall: String // "on" | "off" | "desconhecido"
}

struct CorePosture: Sendable, Equatable {
    let filevault: Bool?
    let sip: Bool?
    let gatekeeper: Bool?
}

enum SystemProbes {
    private static let loopbackAddrs: Set<String> = ["127.0.0.1", "::1"]
    private static let utmpxLock = NSLock()

    static func extractPort(_ addr: String) -> String {
        guard let idx = addr.lastIndex(of: ":") else { return "" }
        return String(addr[addr.index(after: idx)...])
    }

    static func extractIP(_ addr: String) -> String {
        guard let idx = addr.lastIndex(of: ":") else { return addr }
        return String(addr[..<idx]).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }

    static func extractProcBase(_ proc: String) -> String {
        guard let first = proc.split(separator: " ").first else { return "" }
        return String(first.split(separator: "/").last ?? first).lowercased()
    }

    static func isLoopback(_ ip: String) -> Bool {
        loopbackAddrs.contains(ip) || ip.hasPrefix("127.")
    }

    /// Single-pass `lsof +c 0 -nP -iTCP` parser returning listeners, established connections, and full entries.
    static func parseLsofTCP(_ raw: String) -> TCPSnapshot {
        var listeners: [String: TCPListener] = [:]
        var rawEstablished: [(proc: String, pid: Int32, user: String, localAddr: String, remoteAddr: String)] = []
        var allEntries: [RawNetworkEntry] = []

        let lines = raw.split(separator: "\n", omittingEmptySubsequences: true)
        guard lines.count > 1 else {
            return TCPSnapshot(listeners: [:], connections: [:], allEntries: [])
        }

        for line in lines.dropFirst() {
            let tokens = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard tokens.count >= 8 else { continue }

            var pidIdx: Int?
            for idx in 1..<max(1, tokens.count - 3) {
                if tokens[idx].allSatisfy(\.isNumber) {
                    let upper = min(tokens.count, idx + 5)
                    if tokens[(idx + 2)..<upper].contains(where: { $0 == "IPv4" || $0 == "IPv6" }) {
                        pidIdx = idx
                        break
                    }
                }
            }
            if pidIdx == nil {
                pidIdx = (1..<tokens.count).first { tokens[$0].allSatisfy(\.isNumber) }
            }
            guard let pIdx = pidIdx, pIdx + 2 < tokens.count,
                  let pid = Int32(tokens[pIdx]) else {
                continue
            }

            let proc = tokens[0..<pIdx].joined(separator: " ").replacingOccurrences(of: "\\x20", with: " ")
            let user = String(tokens[pIdx + 1])
            let lastTok = String(tokens[tokens.count - 1])
            let hasState = lastTok.hasPrefix("(") && lastTok.hasSuffix(")")
            let state = hasState ? lastTok : ""
            let addrSpec = hasState ? String(tokens[tokens.count - 2]) : lastTok

            if state == "(LISTEN)" {
                let ip = extractIP(addrSpec)
                let port = extractPort(addrSpec)
                guard !port.isEmpty else { continue }
                allEntries.append(RawNetworkEntry(
                    proc: proc,
                    pid: pid,
                    user: user,
                    localEndpoint: addrSpec,
                    remoteEndpoint: "",
                    port: port,
                    direction: .listening
                ))
                if !isLoopback(ip), listeners[port] == nil {
                    listeners[port] = TCPListener(port: port, proc: proc, ip: ip, pid: pid, user: user)
                }
            } else if state == "(ESTABLISHED)", let arrow = addrSpec.range(of: "->") {
                let localAddr = String(addrSpec[..<arrow.lowerBound])
                let remoteAddr = String(addrSpec[arrow.upperBound...])
                rawEstablished.append((proc, pid, user, localAddr, remoteAddr))
            }
        }

        let publicPorts = Set(listeners.keys)
        var connections: [TCPConnectionKey: TCPConnection] = [:]

        for item in rawEstablished {
            let remoteIP = extractIP(item.remoteAddr)
            let remotePort = extractPort(item.remoteAddr)
            let localPort = extractPort(item.localAddr)
            let isInbound = publicPorts.contains(localPort)
            let dirEnum: NetworkDirection = isInbound ? .inbound : .outbound
            allEntries.append(RawNetworkEntry(
                proc: item.proc,
                pid: item.pid,
                user: item.user,
                localEndpoint: item.localAddr,
                remoteEndpoint: item.remoteAddr,
                port: isInbound ? localPort : remotePort,
                direction: dirEnum
            ))
            guard !isLoopback(remoteIP) else { continue }
            let dirStr = isInbound ? "ENTRADA" : "SAIDA"
            let key = TCPConnectionKey(proc: item.proc, remoteIP: remoteIP, remotePort: remotePort, direction: dirStr)
            connections[key] = TCPConnection(
                proc: item.proc,
                pid: item.pid,
                user: item.user,
                localAddr: item.localAddr,
                remoteIP: remoteIP,
                remotePort: remotePort,
                direction: dirStr
            )
        }

        return TCPSnapshot(listeners: listeners, connections: connections, allEntries: allEntries)
    }

    static func snapshotTCP() -> TCPSnapshot {
        parseLsofTCP(runShell(["/usr/sbin/lsof", "+c", "0", "-nP", "-iTCP"], timeout: 10))
    }

    /// Native in-process tunnel/VPN process detector using `libproc` (zero `ps` subprocesses).
    static func listRunningTunnels(matching names: Set<String>) -> [String: String] {
        guard !names.isEmpty else { return [:] }
        let byteCount = proc_listallpids(nil, 0)
        guard byteCount > 0 else { return [:] }
        let count = Int(byteCount) / MemoryLayout<pid_t>.size + 64
        var pids = [pid_t](repeating: 0, count: count)
        let actualBytes = proc_listallpids(&pids, Int32(count * MemoryLayout<pid_t>.size))
        guard actualBytes > 0 else { return [:] }
        let actualCount = Int(actualBytes) / MemoryLayout<pid_t>.size

        var found: [String: String] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4096)
        for i in 0..<actualCount {
            let pid = pids[i]
            guard pid > 0 else { continue }
            let len = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
            guard len > 0 else { continue }
            let path = String(decoding: pathBuf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
            let base = URL(fileURLWithPath: path).lastPathComponent.lowercased()
            if names.contains(base), found[base] == nil {
                found[base] = path
            }
        }
        return found
    }

    /// Native in-process active login reader via Darwin `utmpx` (zero `who` subprocesses).
    static func listActiveLogins() -> [LoginSessionKey: String] {
        utmpxLock.lock()
        defer { utmpxLock.unlock() }
        var sessions: [LoginSessionKey: String] = [:]
        setutxent()
        defer { endutxent() }
        while let entryPtr = getutxent() {
            let entry = entryPtr.pointee
            guard entry.ut_type == USER_PROCESS else { continue }
            let user = withUnsafeBytes(of: entry.ut_user) { raw in
                let bytes = raw.prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }
            let tty = withUnsafeBytes(of: entry.ut_line) { raw in
                let bytes = raw.prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }
            var host = withUnsafeBytes(of: entry.ut_host) { raw in
                let bytes = raw.prefix { $0 != 0 }
                return String(decoding: bytes, as: UTF8.self)
            }.trimmingCharacters(in: .whitespacesAndNewlines)

            // Ignore local X11 display markers like ":0"
            if host.range(of: #"^:\d+(?:\.\d+)?$"#, options: .regularExpression) != nil {
                host = ""
            }
            if !user.isEmpty && !tty.isEmpty {
                sessions[LoginSessionKey(user: user, tty: tty)] = host
            }
        }
        return sessions
    }

    static func hashFile(_ path: String) -> String {
        guard let fh = FileHandle(forReadingAtPath: path) else { return "" }
        defer { try? fh.close() }
        var hasher = SHA256()
        while true {
            let chunk = (try? fh.read(upToCount: 65536)) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func hashDirectories(_ paths: [String]) -> [String: String] {
        let fm = FileManager.default
        var digests: [String: String] = [:]
        for base in paths {
            guard let names = try? fm.contentsOfDirectory(atPath: base) else { continue }
            for name in names {
                let fp = (base as NSString).appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: fp, isDirectory: &isDir), !isDir.boolValue else { continue }
                let digest = hashFile(fp)
                digests[fp] = digest.isEmpty ? "ilegivel" : digest
            }
        }
        return digests
    }

    static func hashCronAndLoginHook() -> String {
        let blob = runShell(["/usr/bin/crontab", "-l"], timeout: 5)
            + runShell(["/usr/bin/defaults", "read", "com.apple.loginwindow", "LoginHook"], timeout: 5)
            + runShell(["/usr/bin/defaults", "read", "com.apple.loginwindow", "LogoutHook"], timeout: 5)
        let digest = SHA256.hash(data: Data(blob.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func listAdmins() -> Set<String> {
        let out = runShell(["/usr/bin/dscl", ".", "-read", "/Groups/admin", "GroupMembership"], timeout: 6)
        let cleaned = out.replacingOccurrences(of: "GroupMembership:", with: "")
        return Set(cleaned.split(whereSeparator: { $0.isWhitespace }).map(String.init))
    }

    static func parseSecurityPosture(fvRaw: String, sipRaw: String, gkRaw: String) -> CorePosture {
        func onOff(_ text: String) -> Bool? {
            let low = text.lowercased()
            if low.contains("enabled") { return true }
            if low.contains("disabled") { return false }
            return nil
        }
        let fvLow = fvRaw.lowercased()
        let fv: Bool? = fvLow.contains("is on") ? true : (fvLow.contains("is off") ? false : nil)
        return CorePosture(filevault: fv, sip: onOff(sipRaw), gatekeeper: onOff(gkRaw))
    }

    static func probeSecurityPosture() -> CorePosture {
        parseSecurityPosture(
            fvRaw: runShell(["/usr/bin/fdesetup", "status"], timeout: 6),
            sipRaw: runShell(["/usr/bin/csrutil", "status"], timeout: 6),
            gkRaw: runShell(["/usr/sbin/spctl", "--status"], timeout: 8)
        )
    }

    /// Zero-subprocess boot timestamp via Darwin `sysctlbyname("kern.boottime")`.
    static func getBootDate() -> Date? {
        var tv = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &tv, &size, nil, 0) == 0, tv.tv_sec > 0 else {
            return nil
        }
        return Date(timeIntervalSince1970: TimeInterval(tv.tv_sec) + TimeInterval(tv.tv_usec) / 1_000_000.0)
    }

    /// Zero-subprocess unique boot session UUID via Darwin `sysctlbyname("kern.bootsessionuuid")`.
    static func getBootSessionUUID() -> String {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0, size > 1 else {
            return ""
        }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buf, &size, nil, 0) == 0 else {
            return ""
        }
        return String(decoding: buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func probeFastToggles(publicPorts: Set<String>) -> FastToggles {
        let sshOn = publicPorts.contains("22") || isLoopbackPortOpen(22)
        let ardOn = publicPorts.contains("5900") || isLoopbackPortOpen(5900)
        let pm = runShell(["/usr/bin/pmset", "-g"], timeout: 5)
        let wompOn = pm.range(of: #"womp\s+1"#, options: .regularExpression) != nil
        let fwOut = runShell(["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"], timeout: 5).lowercased()
        let fwState = fwOut.contains("enabled") ? "on" : (fwOut.contains("disabled") ? "off" : "desconhecido")
        return FastToggles(ssh: sshOn, womp: wompOn, ard: ardOn, firewall: fwState)
    }
}

/// Lightweight forensic snapshotter with cooldown throttling for critical alerts only.
final class EvidenceCapturer: @unchecked Sendable {
    private let cooldownSeconds: TimeInterval
    private let lock = NSLock()
    private var lastCapture: TimeInterval = 0

    init(cooldownSeconds: TimeInterval = 90.0) {
        self.cooldownSeconds = cooldownSeconds
    }

    @discardableResult
    func capture(in evidDir: URL, tag: String) -> URL? {
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        if lastCapture > 0 && (now - lastCapture) < cooldownSeconds {
            lock.unlock()
            return nil
        }
        lastCapture = now
        lock.unlock()

        let outURL = evidDir.appendingPathComponent("\(Formatters.compactStamp.string(from: Date()))_\(tag).txt")
        let sections: [(String, String)] = [
            ("data", Formatters.timestamp.string(from: Date())),
            ("conexoes", runShell(["/usr/sbin/lsof", "+c", "0", "-nP", "-iTCP"], timeout: 10)),
            ("sessoes", runShell(["/usr/bin/who"], timeout: 5)),
            ("admins", runShell(["/usr/bin/dscl", ".", "-read", "/Groups/admin", "GroupMembership"], timeout: 5)),
            ("firewall", runShell(["/usr/libexec/ApplicationFirewall/socketfilterfw", "--getglobalstate"], timeout: 5)),
            ("processos", runShell(["/bin/ps", "-axo", "pid,ppid,user,lstart,comm"], timeout: 8)),
        ]
        let content = sections.map { "===== \($0.0) =====\n\($0.1)\n\n" }.joined()
        return writePrivateAtomically(Data(content.utf8), to: outURL, permissions: 0o600) ? outURL : nil
    }
}
