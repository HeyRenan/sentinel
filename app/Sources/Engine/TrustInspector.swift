import Darwin
import Foundation
import Security

enum TrustTier: String, Sendable, Equatable {
    case apple
    case developer
    case adhoc
    case unsigned
    case invalid
    case unknown

    var defaultLabel: String {
        switch self {
        case .apple:     return tr("Apple (system)", pt: "Apple (sistema)")
        case .developer: return tr("Signed developer", pt: "Desenvolvedor assinado")
        case .adhoc:     return tr("Ad-hoc signed", pt: "Assinatura local (ad-hoc)")
        case .unsigned:  return tr("Unsigned", pt: "Sem assinatura")
        case .invalid:   return tr("Invalid signature", pt: "Assinatura inválida")
        case .unknown:   return tr("Unknown", pt: "Desconhecido")
        }
    }
}

struct BinaryTrust: Sendable, Equatable {
    let path: String
    let tier: TrustTier
    let teamID: String
    let signer: String
    let identifier: String

    init(
        path: String,
        tier: TrustTier,
        teamID: String = "",
        signer: String = "",
        identifier: String = ""
    ) {
        self.path = path
        self.tier = tier
        self.teamID = teamID
        self.signer = signer
        self.identifier = identifier
    }

    var label: String {
        if tier == .developer && !signer.isEmpty {
            return signer
        }
        return tier.defaultLabel
    }

    func asEventData() -> [String: String] {
        var out: [String: String] = [
            "trust": tier.rawValue,
            "trust_label": label,
        ]
        if !path.isEmpty { out["exe_path"] = path }
        if !teamID.isEmpty { out["team_id"] = teamID }
        if !signer.isEmpty { out["signer"] = signer }
        if !identifier.isEmpty { out["bundle_id"] = identifier }
        return out
    }
}

func cleanSigningAuthority(_ raw: String) -> String {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    let prefixes = [
        "Developer ID Application: ",
        "Developer ID Installer: ",
        "Apple Distribution: ",
        "Apple Development: ",
        "Mac Developer: ",
    ]
    for prefix in prefixes where text.hasPrefix(prefix) {
        text = String(text.dropFirst(prefix.count))
        break
    }
    if let range = text.range(of: #"\s*\([A-Z0-9]{8,12}\)\s*$"#, options: .regularExpression) {
        text.removeSubrange(range)
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? raw.trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
}

func resolvePIDExecutable(_ pid: Int32) -> String {
    guard pid > 0 else { return "" }
    var buf = [CChar](repeating: 0, count: 4096)
    let len = proc_pidpath(pid, &buf, UInt32(buf.count))
    guard len > 0 else { return "" }
    return String(decoding: buf.prefix(Int(len)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
}

func extractPlistExecutable(_ plistPath: String) -> String {
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: plistPath)),
          let raw = try? PropertyListSerialization.propertyList(from: data, format: nil),
          let dict = raw as? [String: Any] else {
        return ""
    }
    if let prog = dict["Program"] as? String {
        let trimmed = prog.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
    }
    if let args = dict["ProgramArguments"] as? [Any], let first = args.first as? String {
        return first.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    return ""
}

enum RiskThreshold {
    static let warning = 40
    static let critical = 80
}

func isPackageManagerPath(_ path: String) -> Bool {
    guard !path.isEmpty else { return false }
    let low = path.lowercased()
    return low.hasPrefix("/opt/homebrew/")
        || low.hasPrefix("/usr/local/cellar/")
        || low.hasPrefix("/usr/local/opt/")
        || low.hasPrefix("/nix/store/")
}

func isSuspiciousLocation(_ path: String) -> Bool {
    guard !path.isEmpty else { return false }
    let low = path.lowercased()
    return low.hasPrefix("/tmp/")
        || low.hasPrefix("/private/tmp/")
        || low.hasPrefix("/var/tmp/")
        || low.hasPrefix("/private/var/tmp/")
        || low.contains("/downloads/")
        || low.contains("/desktop/")
}

func scoreRisk(
    base: Int,
    trust: BinaryTrust? = nil,
    remotePort: Bool = false,
    tempLocation: Bool = false,
    away: Bool = false,
    correlatedWith: String = ""
) -> (score: Int, reasons: [String]) {
    var score = base
    var reasons: [String] = []

    if let trust {
        switch trust.tier {
        case .invalid:
            score += 45
            reasons.append(tr("Invalid or tampered code signature", pt: "Assinatura digital inválida ou adulterada"))
        case .unsigned:
            score += 30
            reasons.append(tr("Unsigned binary", pt: "Binário sem assinatura de código"))
        case .adhoc:
            if isPackageManagerPath(trust.path) {
                score += 5
                reasons.append(tr("Local signature (package manager)", pt: "Assinatura local (gerenciador de pacotes)"))
            } else {
                score += 15
                reasons.append(tr("Ad-hoc signature (unverified developer)", pt: "Assinatura local (ad-hoc, sem desenvolvedor verificado)"))
            }
        case .developer:
            let teamSuffix = trust.teamID.isEmpty ? "" : " (\(trust.teamID))"
            reasons.append(tr("Signed by \(trust.label)\(teamSuffix)", pt: "Assinado por \(trust.label)\(teamSuffix)"))
        case .apple:
            reasons.append(tr("Signed by Apple", pt: "Binário assinado pela Apple"))
        case .unknown:
            break
        }
    }

    if remotePort {
        score += 35
        reasons.append(tr("Sensitive remote-access port", pt: "Porta sensível de acesso remoto"))
    }
    if tempLocation {
        score += 30
        reasons.append(tr("Executable in temp or user folder", pt: "Executável em pasta temporária ou de usuário"))
    }
    if away {
        score += 15
        reasons.append(tr("Occurred outside work hours or in Away Mode", pt: "Ocorreu fora do expediente ou em modo ausente"))
    }
    if !correlatedWith.isEmpty {
        score += 15
        reasons.append(tr("Correlated with recent event (\(correlatedWith))", pt: "Correlacionado com evento recente (\(correlatedWith))"))
    }

    return (max(0, min(100, score)), reasons)
}

/// Native macOS code-signing verifier backed by Security.framework (zero `codesign` subprocesses).
final class TrustInspector: @unchecked Sendable {
    private struct CacheKey: Hashable {
        let path: String
        let mtimeSec: Int
        let mtimeNsec: Int
        let size: Int64
    }

    private let lock = NSLock()
    private var trustedTeams: Set<String>
    private var trustedPaths: Set<String>
    private var cache: [CacheKey: BinaryTrust] = [:]
    private let maxCacheEntries = 512

    private static let appleRequirement: SecRequirement? = {
        var req: SecRequirement?
        let status = SecRequirementCreateWithString("anchor apple" as CFString, [], &req)
        return status == errSecSuccess ? req : nil
    }()

    init(trustedTeams: Set<String> = [], trustedPaths: Set<String> = []) {
        self.trustedTeams = Set(trustedTeams.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty })
        self.trustedPaths = Set(trustedPaths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }

    func updateRules(trustedTeams: Set<String>, trustedPaths: Set<String>) {
        lock.lock()
        defer { lock.unlock() }
        self.trustedTeams = Set(trustedTeams.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() }.filter { !$0.isEmpty })
        self.trustedPaths = Set(trustedPaths.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }

    func isUserTrusted(_ trust: BinaryTrust) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if !trust.path.isEmpty && trustedPaths.contains(trust.path) {
            return true
        }
        if trust.tier == .developer && !trust.teamID.isEmpty && trustedTeams.contains(trust.teamID.uppercased()) {
            return true
        }
        return false
    }

    func inspectPID(_ pid: Int32) -> BinaryTrust {
        inspectPath(resolvePIDExecutable(pid))
    }

    func inspectPath(_ rawPath: String) -> BinaryTrust {
        let clean = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return BinaryTrust(path: "", tier: .unknown) }

        var st = stat()
        guard stat(clean, &st) == 0 else {
            return BinaryTrust(path: clean, tier: .unknown)
        }
        let key = CacheKey(
            path: clean,
            mtimeSec: st.st_mtimespec.tv_sec,
            mtimeNsec: st.st_mtimespec.tv_nsec,
            size: Int64(st.st_size)
        )

        lock.lock()
        if let cached = cache[key] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let result = Self.evaluateCodeSignature(at: clean)

        lock.lock()
        if cache.count >= maxCacheEntries {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = result
        lock.unlock()
        return result
    }

    private static func evaluateCodeSignature(at path: String) -> BinaryTrust {
        let url = URL(fileURLWithPath: path)
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return BinaryTrust(path: path, tier: .unknown)
        }

        // Fast signature validity check (skips deep bundle resource walk for huge apps while verifying code seal).
        let basicFlags = SecCSFlags(rawValue: kSecCSDoNotValidateResources)
        let verifyStatus = SecStaticCodeCheckValidity(code, basicFlags, nil)
        if verifyStatus == errSecCSUnsigned {
            return BinaryTrust(path: path, tier: .unsigned)
        }

        var infoCF: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        let infoStatus = SecCodeCopySigningInformation(code, infoFlags, &infoCF)
        let info = (infoStatus == errSecSuccess ? (infoCF as? [String: Any]) : nil) ?? [:]

        let identifier = (info[kSecCodeInfoIdentifier as String] as? String) ?? ""
        let rawTeam = (info[kSecCodeInfoTeamIdentifier as String] as? String) ?? ""
        let teamID = (rawTeam == "not set") ? "" : rawTeam
        let sigFlags = (info[kSecCodeInfoFlags as String] as? UInt32) ?? 0
        let isAdhoc = (sigFlags & 0x0002) != 0 // kSecCodeSignatureAdhoc

        var signer = ""
        if let certs = info[kSecCodeInfoCertificates as String] as? [SecCertificate],
           let firstCert = certs.first {
            var cn: CFString?
            if SecCertificateCopyCommonName(firstCert, &cn) == errSecSuccess, let name = cn as String? {
                signer = cleanSigningAuthority(name)
            }
        }

        if verifyStatus != errSecSuccess {
            return BinaryTrust(path: path, tier: .invalid, teamID: teamID, signer: signer, identifier: identifier)
        }

        if let appleReq = appleRequirement,
           SecStaticCodeCheckValidity(code, basicFlags, appleReq) == errSecSuccess {
            return BinaryTrust(path: path, tier: .apple, teamID: "APPLE", signer: "Apple", identifier: identifier)
        }

        if isAdhoc || (signer.isEmpty && teamID.isEmpty) {
            return BinaryTrust(path: path, tier: .adhoc, identifier: identifier)
        }

        if !teamID.isEmpty || !signer.isEmpty {
            return BinaryTrust(path: path, tier: .developer, teamID: teamID, signer: signer, identifier: identifier)
        }

        return BinaryTrust(path: path, tier: .unsigned, identifier: identifier)
    }
}

/// Sliding-window incident correlator linking distinct security signals within 10 minutes.
final class IncidentCorrelator: @unchecked Sendable {
    private let lock = NSLock()
    private let windowSeconds: TimeInterval
    private var recent: [(ts: TimeInterval, kind: String, title: String)] = []

    init(windowSeconds: TimeInterval = 600.0) {
        self.windowSeconds = windowSeconds
    }

    func recordAndCorrelate(kind: String, title: String, now: TimeInterval? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        let ts = now ?? ProcessInfo.processInfo.systemUptime
        let cutoff = ts - windowSeconds
        recent.removeAll { $0.ts < cutoff }

        var correlated = ""
        for item in recent.reversed() where item.kind != kind {
            correlated = item.title
            break
        }

        recent.append((ts, kind, title))
        if recent.count > 32 {
            recent = Array(recent.suffix(32))
        }
        return correlated
    }
}
