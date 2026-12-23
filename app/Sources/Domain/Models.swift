import SwiftUI

private enum FlexibleStringValue: Decodable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else {
            self = .string("")
        }
    }

    var stringValue: String {
        switch self {
        case .string(let v): return v
        case .int(let v):    return String(v)
        case .double(let v): return String(v)
        case .bool(let v):   return v ? "true" : "false"
        }
    }
}

struct Event: Identifiable, Decodable, Sendable {
    let ts: String
    let kind: String
    let msg: String
    let alert: Bool?
    let crit: Bool?
    let offhours: Bool?
    let h: String?
    let data: [String: String]?
    let title: String?
    let summary: String?
    let guidance: String?
    let categoryKey: String?
    let risk: Int?
    let reasons: [String]?

    enum CodingKeys: String, CodingKey {
        case ts, kind, msg, alert, crit, offhours, h, data
        case title, summary, guidance, risk, reasons
        case categoryKey = "category"
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        ts = try container.decode(String.self, forKey: .ts)
        kind = try container.decode(String.self, forKey: .kind)
        msg = try container.decode(String.self, forKey: .msg)
        alert = try? container.decodeIfPresent(Bool.self, forKey: .alert)
        crit = try? container.decodeIfPresent(Bool.self, forKey: .crit)
        offhours = try? container.decodeIfPresent(Bool.self, forKey: .offhours)
        h = try? container.decodeIfPresent(String.self, forKey: .h)
        if let flexible = try? container.decodeIfPresent([String: FlexibleStringValue].self, forKey: .data) {
            data = flexible.mapValues { $0.stringValue }
        } else {
            data = nil
        }
        title = try? container.decodeIfPresent(String.self, forKey: .title)
        summary = try? container.decodeIfPresent(String.self, forKey: .summary)
        guidance = try? container.decodeIfPresent(String.self, forKey: .guidance)
        categoryKey = try? container.decodeIfPresent(String.self, forKey: .categoryKey)
        risk = try? container.decodeIfPresent(Int.self, forKey: .risk)
        reasons = try? container.decodeIfPresent([String].self, forKey: .reasons)
    }

    init(
        ts: String,
        kind: String,
        msg: String,
        alert: Bool,
        crit: Bool = false,
        offhours: Bool = false,
        h: String,
        data: [String: String]? = nil,
        title: String? = nil,
        summary: String? = nil,
        guidance: String? = nil,
        categoryKey: String? = nil,
        risk: Int? = nil,
        reasons: [String]? = nil
    ) {
        self.ts = ts
        self.kind = kind
        self.msg = msg
        self.alert = alert
        self.crit = crit
        self.offhours = offhours
        self.h = h
        self.data = data
        self.title = title
        self.summary = summary
        self.guidance = guidance
        self.categoryKey = categoryKey
        self.risk = risk
        self.reasons = reasons
    }

    var id: String { h ?? (ts + msg) }
    var isCrit: Bool { crit ?? false }
    var isAlert: Bool { alert ?? false }
    var isOffhours: Bool { offhours ?? false }
    var isAwayEvent: Bool { isOffhours || kind == "physical" }
    var severityLabel: String {
        if isCrit { return tr("Critical", pt: "Crítico") }
        if isAlert { return tr("Warning", pt: "Aviso") }
        return tr("Info", pt: "Info")
    }
    var severityColor: Color { isCrit ? .red : (isAlert ? .orange : .secondary) }

    var category: EventCategory {
        if let key = categoryKey, let resolved = EventCategory.fromKey(key) {
            return resolved
        }
        return EventCategory.of(kind)
    }

    var categoryName: String { category.displayName }
    var humanTitle: String {
        if let title, !title.isEmpty { return title }
        return humanizeEvent(self)
    }
    var cleanSubtitle: String {
        if let summary, !summary.isEmpty { return summary }
        return eventSubtitle(self)
    }
    var effectiveGuidance: String {
        if let guidance, !guidance.isEmpty { return guidance }
        return eventGuidance(self)
    }
}

enum EventCategory: String, CaseIterable, Identifiable {
    case system = "Sistema"
    case network = "Rede"
    case access = "Acesso"
    case other = "Outro"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .system:  return tr("System", pt: "Sistema")
        case .network: return tr("Network", pt: "Rede")
        case .access:  return tr("Access", pt: "Acesso")
        case .other:   return tr("Other", pt: "Outro")
        }
    }
    var icon: String {
        switch self {
        case .system:  return "gearshape.2"
        case .network: return "network"
        case .access:  return "key.fill"
        case .other:   return "questionmark.circle"
        }
    }

    static func fromKey(_ key: String) -> EventCategory? {
        switch key.lowercased() {
        case "system":  return .system
        case "network": return .network
        case "access":  return .access
        case "other":   return .other
        default:        return nil
        }
    }

    static func of(_ kind: String) -> EventCategory {
        switch kind {
        case "conn", "revshell", "tunel", "tunel_ok", "listener", "listener_ok", "lan", "dns", "wifi", "watch_host":
            return .network
        case "auth", "login", "toggle", "admin", "panel_fail", "physical":
            return .access
        case "persist", "tamper", "clock", "clock_ok", "erro", "ack", "info":
            return .system
        default:
            return .other
        }
    }
}

struct ActiveSession: Identifiable, Equatable, Sendable {
    let user: String
    let tty: String
    let origin: String

    var id: String { "\(user)|\(tty)|\(origin)" }
}

struct Posture: Equatable, Sendable {
    let ts: Int
    let ssh: Bool?
    let womp: Bool?
    let ard: Bool?
    let firewall: String?
    let poll: Int?
    let `protected`: [String: Bool]?
    let filevault: Bool?
    let sip: Bool?
    let gatekeeper: Bool?
}

struct PostureCard: Identifiable {
    var id: String { title }
    let icon: String
    let title: String
    let value: String
    let color: Color
    var isRisk: Bool = false
    var page: Page? = nil
    var toggleKey: String? = nil
    var toggleOn: Bool = false
}

struct AlertNotice: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var actionTitle: String? = nil
    var actionURL: URL? = nil
}

enum ConfirmAction: Identifiable {
    case cutSSH
    case clearPanel
    case protectLogs
    case killProcess(pid: Int32, name: String)

    var id: String {
        switch self {
        case .cutSSH:                   return "cutSSH"
        case .clearPanel:               return "clearPanel"
        case .protectLogs:              return "protectLogs"
        case .killProcess(let pid, _):  return "kill-\(pid)"
        }
    }

    var title: String {
        switch self {
        case .cutSSH:                   return tr("Terminate SSH access?", pt: "Encerrar acesso SSH?")
        case .clearPanel:               return tr("Clear dashboard view?", pt: "Limpar vista do painel?")
        case .protectLogs:              return tr("Protect audit logs from edits?", pt: "Proteger histórico contra alteração?")
        case .killProcess(_, let name): return tr("Terminate \(name)?", pt: "Encerrar \(name)?")
        }
    }

    var message: String {
        switch self {
        case .cutSSH:
            return tr(
                "Terminates active SSH sessions and disables Remote Login on port 22. Administrator authentication will be required.",
                pt: "Encerra sessões SSH ativas e desativa o Login Remoto na porta 22. Será solicitada autenticação de administrador."
            )
        case .clearPanel:
            return tr(
                "Hides older records from the interface. The tamper-evident log on disk remains intact.",
                pt: "Oculta os registros anteriores na interface. O histórico íntegro no disco permanece preservado."
            )
        case .protectLogs:
            return tr(
                "Applies the append-only (sappnd) flag to log files. Removing it later requires macOS Recovery Mode.",
                pt: "Aplica a flag append-only (sappnd) nos logs. A remoção exigirá inicialização em modo de recuperação."
            )
        case .killProcess(let pid, let name):
            return tr(
                "Sends SIGTERM to terminate \(name) (PID \(pid)). Unsaved data in this process may be lost.",
                pt: "Envia SIGTERM para encerrar o processo \(name) (PID \(pid)). Dados não salvos neste processo podem ser perdidos."
            )
        }
    }

    var confirmLabel: String {
        switch self {
        case .cutSSH:      return tr("Disable SSH", pt: "Encerrar acesso")
        case .clearPanel:  return tr("Clear view", pt: "Limpar painel")
        case .protectLogs: return tr("Protect logs", pt: "Proteger logs")
        case .killProcess: return tr("Terminate process", pt: "Encerrar processo")
        }
    }
}

enum Page: String, CaseIterable, Identifiable {
    case resumo  = "Resumo"
    case eventos = "Eventos"
    case rede    = "Rede"
    case config  = "Configurações"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .resumo:  return tr("Summary", pt: "Resumo")
        case .eventos: return tr("Events", pt: "Eventos")
        case .rede:    return tr("Network", pt: "Rede")
        case .config:  return tr("Settings", pt: "Configurações")
        }
    }
    var icon: String {
        switch self {
        case .resumo:  return "gauge.medium"
        case .eventos: return "list.bullet.rectangle"
        case .rede:    return "network"
        case .config:  return "gearshape"
        }
    }
}

struct DetailField: Identifiable {
    let id = UUID()
    let label: String
    let value: String
}

enum AckState {
    case unavailable
    case available
    case confirmed
}

struct EvidenceEntry: Sendable {
    let ts: Date
    let url: URL
}

struct StatusSummary: Sendable {
    var allEvents: [Event] = []
    var visibleEvents: [Event] = []
    var awayEvents: [Event] = []
    var recentAlerts: [Event] = []
    var hiddenEvents: [Event] = []
    var ackedHashes: Set<String> = []
    var unackedAlertCount = 0
    var hasUnackedCritical = false
    var hasUnackedWarning = false
}
