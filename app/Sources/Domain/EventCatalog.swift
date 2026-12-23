import Foundation

func humanizeEvent(_ event: Event) -> String {
    let msg = event.msg
    let low = msg.lowercased()
    let subtype = event.data?["subtype"] ?? ""

    switch event.kind {
    case "auth":
        if subtype == "auth_ok" || low.contains("aceit") || low.contains("accepted") {
            return tr("Authentication succeeded", pt: "Login autenticado com sucesso")
        }
        return tr("Authentication failed", pt: "Falha de autenticação")
    case "conn":
        return msg.hasPrefix("ENTRADA")
            ? tr("Inbound connection received", pt: "Conexão de entrada recebida")
            : tr("Outbound connection established", pt: "Conexão de saída estabelecida")
    case "revshell":
        return tr("Shell with external connection", pt: "Shell com conexão externa ativa")
    case "tunel":
        return tr("Active tunnel or VPN", pt: "Túnel ou VPN ativo")
    case "login":
        return (subtype == "remote" || msg.hasPrefix("LOGIN REMOTO"))
            ? tr("Remote session started", pt: "Sessão remota iniciada")
            : tr("Local session started", pt: "Sessão local iniciada")
    case "listener":
        return tr("New listening service", pt: "Novo serviço aceitando conexões")
    case "listener_ok":
        return tr("Allowed listening service", pt: "Serviço em escuta permitido")
    case "persist":
        switch subtype {
        case "hosts":            return tr("/etc/hosts modified", pt: "Arquivo /etc/hosts alterado")
        case "authkeys":         return tr("SSH authorized_keys modified", pt: "Chave SSH autorizada alterada")
        case "authkeys_removed": return tr("authorized_keys removed", pt: "Arquivo authorized_keys removido")
        case "plist_removed":    return tr("Launch item removed", pt: "Item de inicialização removido")
        case "plist_changed":    return tr("Launch item modified", pt: "Item de inicialização alterado")
        case "plist_new":        return tr("New launch item", pt: "Novo item de inicialização")
        case "cron":             return tr("Scheduled task (cron/login hook) changed", pt: "Tarefa agendada (cron/loginhook) alterada")
        default:
            if low.contains("/etc/hosts") { return tr("/etc/hosts modified", pt: "Arquivo /etc/hosts alterado") }
            if low.contains("authorized_keys") {
                return low.contains("removido")
                    ? tr("authorized_keys removed", pt: "Arquivo authorized_keys removido")
                    : tr("SSH authorized_keys modified", pt: "Chave SSH autorizada alterada")
            }
            if low.contains("removida") { return tr("Launch item removed", pt: "Item de inicialização removido") }
            if low.contains("alterada") { return tr("Launch item modified", pt: "Item de inicialização alterado") }
            if low.contains("cron") { return tr("Scheduled task (cron/login hook) changed", pt: "Tarefa agendada (cron/loginhook) alterada") }
            return tr("New launch item", pt: "Novo item de inicialização")
        }
    case "toggle":
        switch subtype {
        case "ssh_on":  return tr("Remote Login (SSH) enabled", pt: "Acesso remoto SSH ativado")
        case "womp_on": return tr("Wake-on-LAN enabled", pt: "Wake-on-LAN ativado")
        case "ard_on":  return tr("Screen Sharing enabled", pt: "Compartilhamento de tela ativado")
        case "fw_off":  return tr("Firewall disabled", pt: "Firewall desativado")
        default:
            if msg.contains("SSH") { return tr("Remote Login (SSH) enabled", pt: "Acesso remoto SSH ativado") }
            if msg.contains("WAKE") { return tr("Wake-on-LAN enabled", pt: "Wake-on-LAN ativado") }
            if msg.contains("ARD") || msg.contains("SHARING") { return tr("Screen Sharing enabled", pt: "Compartilhamento de tela ativado") }
            if msg.contains("FIREWALL") { return tr("Firewall disabled", pt: "Firewall desativado") }
            return tr("System protection changed", pt: "Alteração na proteção do sistema")
        }
    case "physical":
        switch subtype {
        case "boot_away":     return tr("Boot outside work hours", pt: "Inicialização fora do expediente")
        case "wake_away":     return tr("Mac woke outside work hours", pt: "Mac acordou fora do expediente")
        case "screen_unlock": return tr("Screen unlocked while away", pt: "Tela desbloqueada durante ausência")
        case "usb_mount":     return tr("External device mounted", pt: "Dispositivo externo conectado")
        default:              return tr("Physical access while away", pt: "Acesso físico durante ausência")
        }
    case "tamper":
        switch subtype {
        case "config_deleted":  return tr("Sentinel config.json deleted", pt: "Arquivo config.json do Sentinel removido")
        case "config_modified": return tr("Sentinel config.json modified externally", pt: "Arquivo config.json alterado externamente")
        case "auth_deleted":    return tr("Sentinel panel.auth deleted", pt: "Arquivo panel.auth do Sentinel removido")
        default:                return tr("Sentinel configuration tampered", pt: "Alteração externa na configuração do Sentinel")
        }
    case "admin":
        return tr("New administrator added", pt: "Novo administrador adicionado")
    case "panel_fail":
        return tr("Failed panel unlock attempt", pt: "Tentativa de desbloqueio com senha incorreta")
    case "ack":
        return tr("Confirmed by owner", pt: "Evento confirmado pelo proprietário")
    case "info":
        return tr("Engine event", pt: "Registro do motor")
    case "erro":
        return tr("Internal monitor error", pt: "Erro interno do monitor")
    default:
        return tr("System event", pt: "Evento do sistema")
    }
}

func eventSubtitle(_ event: Event) -> String {
    let data = event.data ?? [:]
    switch event.kind {
    case "listener", "listener_ok":
        let proc = data["proc"] ?? ""
        let ip = data["ip"] ?? ""
        let port = data["port"] ?? ""
        let endpoint = (!ip.isEmpty && !port.isEmpty) ? "\(ip):\(port)" : port
        return [proc, endpoint].filter { !$0.isEmpty }.joined(separator: " · ").nonEmptyOr(event.msg)
    case "tunel":
        if let proc = data["proc"], !proc.isEmpty {
            return tr("Process: \(proc)", pt: "Processo: \(proc)")
        }
        return event.msg
    case "conn", "revshell":
        let proc = data["proc"] ?? ""
        let dst = data["dst"] ?? ""
        let user = data["user"] ?? ""
        let parts = [proc, dst, user.isEmpty ? "" : tr("user \(user)", pt: "usuário \(user)")].filter { !$0.isEmpty }
        return parts.joined(separator: " · ").nonEmptyOr(event.msg)
    case "login":
        let user = data["user"] ?? ""
        let tty = data["tty"] ?? ""
        let origin = data["origem"] ?? ""
        let who = (!user.isEmpty && !tty.isEmpty) ? "\(user)@\(tty)" : user
        let parts = [who, origin.isEmpty ? "" : tr("from \(origin)", pt: "de \(origin)")].filter { !$0.isEmpty }
        return parts.joined(separator: " · ").nonEmptyOr(event.msg)
    case "auth":
        let svc = data["servico"] ?? ""
        let parts = [svc, event.msg.replacingOccurrences(of: "\(svc): ", with: "")].filter { !$0.isEmpty }
        return parts.joined(separator: " · ").nonEmptyOr(event.msg)
    case "persist":
        if let path = data["path"], !path.isEmpty {
            return path
        }
        return event.msg
    case "physical":
        if let volume = data["volume"], !volume.isEmpty {
            return data["path"].map { "\(volume) · \($0)" } ?? volume
        }
        if let detail = data["detail"], !detail.isEmpty {
            return detail
        }
        return event.msg
    case "admin":
        if let user = data["user"], !user.isEmpty {
            return tr("Account: \(user)", pt: "Conta: \(user)")
        }
        return event.msg
    case "ack":
        let targetKind = data["event_kind"] ?? ""
        let targetTs = data["event_ts"] ?? ""
        return [targetKind, targetTs].filter { !$0.isEmpty }.joined(separator: " · ").nonEmptyOr(event.msg)
    default:
        return event.msg
    }
}

private extension String {
    func nonEmptyOr(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }
}

func eventGuidance(_ event: Event) -> String {
    let low = event.msg.lowercased()
    let subtype = event.data?["subtype"] ?? ""
    switch event.kind {
    case "auth":
        return (subtype == "auth_ok" || low.contains("aceit") || low.contains("accepted"))
            ? tr(
                "Confirm this login was legitimate. If you do not recognize the source, revoke keys and change your password.",
                pt: "Confirme se o acesso foi legítimo. Se não reconhecer a origem, revogue chaves e altere a senha."
            )
            : tr(
                "Isolated failures can happen on local networks; repeated sequences indicate brute-force attempts.",
                pt: "Falhas isoladas podem ser tentativas na rede; sequências repetidas indicam força bruta."
            )
    case "conn":
        return tr(
            "Check the process and remote port involved. Terminate unrecognized services.",
            pt: "Verifique o processo e a porta remota associados. Encerre serviços não reconhecidos."
        )
    case "revshell":
        return tr(
            "A shell or script opened an external connection outside standard web ports. Terminate it if unrecognized.",
            pt: "Um interpretador de shell estabeleceu conexão externa. Encerre o processo se não reconhecer a atividade."
        )
    case "tunel":
        return tr(
            "A reverse tunnel exposes local services externally. Ignore it if expected, or terminate the process.",
            pt: "Processo de túnel reverso em execução. Caso seja uma ferramenta esperada, adicione à confiança."
        )
    case "login":
        return tr(
            "Confirm the session is legitimate. Otherwise disable SSH and rotate credentials.",
            pt: "Confirme a legitimidade da sessão. Caso contrário, desative o SSH e altere as credenciais."
        )
    case "listener":
        return tr(
            "A new process is listening on a network interface. Trust the developer if expected.",
            pt: "Novo processo escutando em interface de rede. Confie no desenvolvedor se for esperado."
        )
    case "persist":
        return tr(
            "A LaunchAgent, LaunchDaemon, cron job, or access file changed. Review the path listed above.",
            pt: "Modificação em LaunchAgents, LaunchDaemons, cron ou arquivos de acesso. Revise o caminho listado."
        )
    case "toggle":
        return tr(
            "A remote access service or system security control changed state.",
            pt: "Mudança detectada em serviço de acesso remoto ou proteção do sistema."
        )
    case "physical":
        switch subtype {
        case "boot_away":
            return tr(
                "Your Mac booted outside your configured work hours. If this was not you, review logins and mounted devices.",
                pt: "O Mac foi inicializado fora do seu horário configurado. Se não foi você, revise eventos de login e dispositivos conectados."
            )
        case "wake_away":
            return tr(
                "Your Mac woke from sleep outside work hours or in Away Mode. This may be Power Nap or physical interaction.",
                pt: "O Mac saiu do repouso fora do horário configurado ou em modo ausente. Pode ser Power Nap ou interação física."
            )
        case "screen_unlock":
            return tr(
                "Someone unlocked your Mac while outside work hours or in Away Mode. Acknowledge it as legitimate if it was you.",
                pt: "Alguém desbloqueou a tela do Mac fora do horário configurado ou em modo ausente. Se foi você, confirme como legítimo."
            )
        case "usb_mount":
            return tr(
                "A removable or external drive (USB/SSD/flash drive) was mounted while you were away. Verify physical access.",
                pt: "Um volume removível ou externo (USB/SSD/pendrive) foi montado durante sua ausência. Verifique se houve acesso físico."
            )
        default:
            return tr(
                "Physical access event recorded while the Away Guard was armed.",
                pt: "Evento de acesso físico registrado durante o período de vigilância."
            )
        }
    case "tamper":
        return tr(
            "Sentinel's local configuration or auth file was changed outside the app. Review your trust rules, schedule, and active sessions.",
            pt: "A configuração local ou arquivo de senha do Sentinel foi alterado fora do app. Revise suas regras de confiança, expediente e sessões ativas."
        )
    case "admin":
        return tr(
            "A new account was added to the admin group. Remove it immediately if unauthorized.",
            pt: "Nova conta no grupo admin. Remova imediatamente se não houver sido autorizada."
        )
    case "panel_fail":
        return tr(
            "An incorrect password was entered on Sentinel's lock screen.",
            pt: "Senha incorreta informada na tela de bloqueio do Sentinel."
        )
    case "ack":
        return tr(
            "Owner confirmation appended to the SHA-256 chain without modifying the original record.",
            pt: "Confirmação registrada na cadeia de auditoria sem alterar o evento original."
        )
    default:
        return tr("Informational record.", pt: "Registro informativo.")
    }
}

func describePortService(_ port: String, proto: String) -> String {
    if port.isEmpty {
        return proto.uppercased()
    }
    switch port {
    case "443", "8443":              return "HTTPS"
    case "80", "8080":               return "HTTP"
    case "53", "5353":               return "DNS / mDNS"
    case "123":                      return "NTP"
    case "993", "143", "995", "110": return tr("Mail (IMAP/POP)", pt: "E-mail (IMAP/POP)")
    case "587", "465", "25":         return tr("Mail (SMTP)", pt: "E-mail (SMTP)")
    case "22":                       return "SSH"
    case "5900", "5901":             return tr("Screen Sharing", pt: "Compartilhamento de tela")
    case "3389":                     return "RDP"
    case "3306", "5432", "33060":    return tr("Database", pt: "Banco de dados")
    case "5228":                     return "Push (Google)"
    case "5223", "5224":             return "Push (Apple)"
    case "3000", "5173", "8000":     return "Dev server"
    default:                         return "TCP :\(port)"
    }
}

func ignorableProcess(for event: Event) -> String? {
    switch event.kind {
    case "listener":
        let proc = (event.data?["proc"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return proc.isEmpty ? nil : proc
    case "tunel":
        if let proc = event.data?["proc"]?.trimmingCharacters(in: .whitespacesAndNewlines), !proc.isEmpty {
            return proc
        }
        let prefix = "TUNEL/VPN RODANDO: "
        guard event.msg.hasPrefix(prefix) else { return nil }
        let rest = event.msg.dropFirst(prefix.count)
        let token = rest.split(whereSeparator: { $0 == " " || $0 == "—" }).first.map(String.init) ?? ""
        return token.isEmpty ? nil : token
    default:
        return nil
    }
}
