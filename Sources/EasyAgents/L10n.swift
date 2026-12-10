import Foundation
import QueueCore

/// Interface languages.
enum Language: String, CaseIterable, Identifiable {
    case en
    case ptBR = "pt-BR"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .en: return "English"
        case .ptBR: return "Português (Brasil)"
        }
    }

    var locale: Locale {
        switch self {
        case .en: return Locale(identifier: "en_US")
        case .ptBR: return Locale(identifier: "pt_BR")
        }
    }

    /// The system language when it is Portuguese, English otherwise.
    static var systemDefault: Language {
        (Locale.preferredLanguages.first ?? "en").hasPrefix("pt") ? .ptBR : .en
    }
}

/// Every string of the interface, in both languages, next to where it is used: `t("Ready", "Pronto")`.
struct L10n {
    let lang: Language

    func callAsFunction(_ en: String, _ pt: String) -> String {
        lang == .en ? en : pt
    }

    // MARK: - Time

    func ago(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, now.timeIntervalSince(date))
        if s < 60 { return self("now", "agora") }
        if s < 3600 { return self("\(Int(s / 60)) min ago", "há \(Int(s / 60)) min") }
        if s < 86400 { return self("\(Int(s / 3600)) h ago", "há \(Int(s / 3600)) h") }
        return self("\(Int(s / 86400)) d ago", "há \(Int(s / 86400)) d")
    }

    func duration(_ seconds: Double) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s) s" }
        if s < 3600 { return "\(s / 60) min" }
        return "\(s / 3600) h \(String(format: "%02d", (s % 3600) / 60))"
    }

    func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate("HHmm")
        return formatter.string(from: date)
    }

    func dayAndTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = lang.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEdMMMHHmm")
        return formatter.string(from: date)
    }

    func inTime(_ date: Date, now: Date = Date()) -> String {
        let text = duration(max(0, date.timeIntervalSince(now)))
        return self("in \(text)", "em \(text)")
    }

    /// "1 file", "3 files" / "1 arquivo", "3 arquivos".
    func count(_ n: Int, _ enOne: String, _ enMany: String, _ ptOne: String, _ ptMany: String) -> String {
        "\(n) " + (n == 1 ? self(enOne, ptOne) : self(enMany, ptMany))
    }

    // MARK: - Queue

    func groupTitle(_ group: QueueGroup) -> String {
        switch group {
        case .waiting: return self("Waiting on you", "Esperando você")
        case .ready: return self("Ready", "Pronto")
        case .working: return self("Working", "Em andamento")
        case .open: return self("Open", "Em aberto")
        case .noData: return self("No hook data", "Sem dados do hook")
        case .closed: return self("Closed", "Fechadas")
        }
    }

    func reason(_ reason: Reason) -> String {
        switch reason {
        case .openPrompt(let what):
            if what == "permission prompt" { return self("Permission prompt open", "Pedido de permissão aberto") }
            if what == "input needed" { return self("Needs your answer", "Precisa da sua resposta") }
            return self("Waiting: \(what)", "Esperando: \(what)")
        case .workingNow: return self("Working now", "Trabalhando agora")
        case .waiting(let kind, let detail):
            switch kind ?? "" {
            case "permission", "permission_prompt": return self("Permission: \(detail)", "Permissão: \(detail)")
            case "elicitation_dialog": return self("An MCP server asks: \(detail)", "Um MCP pergunta: \(detail)")
            case "agent_needs_input": return self("Needs you: \(detail)", "Precisa de você: \(detail)")
            default: return detail
            }
        case .staleWaiting(let days, let detail):
            return self("Waiting for more than \(days) days: \(detail)", "Esperando há mais de \(days) dias: \(detail)")
        case .turnRunning: return self("Turn in progress", "Turno em andamento")
        case .stoppedMidTurn: return self("Stopped mid-turn", "Parou no meio do turno")
        case .asksQuestion: return self("Asks you a question", "Fez uma pergunta")
        case .staleQuestion(let days):
            return self("Question unanswered for more than \(days) days", "Pergunta sem resposta há mais de \(days) dias")
        case .finished: return self("Turn finished", "Terminou o turno")
        case .failed(let error): return self("Error: \(error)", "Erro: \(error)")
        case .closedMidTurn: return self("Closed mid-turn", "Fechada no meio do turno")
        case .closed: return self("Closed", "Fechada")
        case .startedNoPrompt: return self("Open, no prompt yet", "Aberta, ainda sem prompt")
        case .backgroundBlocked: return self("Background session blocked", "Sessão em background bloqueada")
        case .backgroundBlockedFor(let days):
            return self("Background session blocked for \(days) d", "Background bloqueada há \(days) d")
        case .backgroundDone: return self("Background session done", "Background concluída")
        case .backgroundEnded(let state): return self("Background session \(state)", "Background \(state)")
        case .idleNoData: return self("Idle, no hook data yet", "Parada, sem dados do hook ainda")
        case .noSignal: return self("No signal", "Sem sinal")
        }
    }

    /// "Running", "Editing serve.ts"… for the tool a session is using.
    func activity(_ activity: Activity) -> (verb: String, detail: String?) {
        let tool = activity.tool
        var detail = activity.detail
        let verb: String
        switch tool {
        case "Bash", "PowerShell": verb = self("Running", "Rodando")
        case "Read": verb = self("Reading", "Lendo")
        case "Edit", "Write", "MultiEdit", "NotebookEdit": verb = self("Editing", "Editando")
        case "Grep", "Glob": verb = self("Searching", "Buscando")
        case "WebFetch": verb = self("Reading the web", "Lendo a web")
        case "WebSearch": verb = self("Searching the web", "Pesquisando na web")
        case "Agent", "Task": verb = self("Running a subagent", "Rodando um subagente")
        case "TaskCreate", "TaskUpdate", "TodoWrite": verb = self("Updating tasks", "Atualizando tarefas"); detail = nil
        case "Compact": verb = self("Compacting the context", "Compactando o contexto")
        case "Skill": verb = self("Using a skill", "Usando uma skill")
        default:
            if tool.hasPrefix("mcp__") {
                // mcp__<server>__<tool>
                let parts = tool.components(separatedBy: "__")
                let server = parts.count > 1 ? parts[1] : "MCP"
                verb = self("Using \(server)", "Usando \(server)")
            } else {
                verb = tool
            }
        }
        if let d = detail, d.hasPrefix("/") {
            detail = (d as NSString).lastPathComponent
        }
        return (verb, detail)
    }

    func sendOutcome(_ outcome: MessageSender.Outcome) -> String {
        switch outcome {
        case .delivered: return self("Sent ✓", "Enviado ✓")
        case .resumedInBackground: return self("Resumed in the background ✓", "Retomada em background ✓")
        case .failed(let why): return self("Not sent: \(why)", "Não enviado: \(why)")
        }
    }
}
