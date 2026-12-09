import Foundation

/// Decides which group a session belongs to. Port of `probe/fila_status.py`.
public enum Classifier {
    public static let staleWaitingDays: Double = 7
    public static let workingSilenceMinutes: Double = 30

    static let questionHints = [
        "quer que eu", "você quer", "voce quer", "prefere", "posso seguir", "posso começar",
        "posso fazer", "devo ", "o que acha", "qual você", "qual voce", "fechamos", "confirma",
        "should i", "want me to", "would you like", "do you want", "shall i", "let me know",
        "which do you", "which one",
    ]

    public struct Verdict: Sendable, Equatable {
        public let group: QueueGroup
        public let reason: String
    }

    // MARK: - Questions

    static func paragraphs(_ text: String) -> [String] {
        var result: [String] = []
        var current: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                if !current.isEmpty { result.append(current.joined(separator: "\n")); current = [] }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { result.append(current.joined(separator: "\n")) }
        return result
    }

    /// True when the last paragraph of the answer asks the user something.
    public static func isQuestion(_ message: String?) -> Bool {
        guard let message = message?.trimmingCharacters(in: .whitespacesAndNewlines), !message.isEmpty else {
            return false
        }
        var last = paragraphs(message).last ?? message
        if last.count > 400 { last = String(last.suffix(400)) }
        if last.contains("?") { return true }
        let low = last.lowercased()
        return questionHints.contains { low.contains($0) }
    }

    // MARK: - Groups

    public static func classify(agent: AgentEntry?, hook: HookState?, now: Date) -> Verdict {
        let t = now.timeIntervalSince1970
        let status = agent?.status
        let bstate = agent?.state
        let started = agent?.startedAt.map { $0 / 1000 }
        let isLive = agent?.pid != nil || agent?.kind == "background"
        let staleSeconds = staleWaitingDays * 86400

        // 1. The live state from `claude agents` wins when it is explicit.
        if status == "waiting" {
            return Verdict(group: .waiting, reason: "pedido aberto: \(agent?.waitingFor ?? "?")")
        }
        if status == "busy" || bstate == "working" {
            return Verdict(group: .working, reason: "trabalhando agora")
        }

        // 2. Hook data.
        if let hook = hook, let state = hook.state {
            let since = hook.stateSince ?? hook.lastEventAt ?? t
            let elapsed = t - since
            switch state {
            case "waiting":
                let detail = hook.waitingDetail ?? hook.waitingFor ?? "?"
                if elapsed > staleSeconds {
                    return Verdict(group: .open, reason: "esperando há mais de \(Int(staleWaitingDays)) dias: \(detail)")
                }
                return Verdict(group: .waiting, reason: "\(waitingLabel(hook.waitingFor)): \(detail)")
            case "working":
                if elapsed < workingSilenceMinutes * 60 {
                    return Verdict(group: .working, reason: "turno em curso")
                }
                return Verdict(group: .open, reason: "parou no meio")
            case "stopped":
                if isQuestion(hook.lastMessage) {
                    if elapsed > staleSeconds {
                        return Verdict(group: .open, reason: "pergunta sem resposta há mais de \(Int(staleWaitingDays)) dias")
                    }
                    return Verdict(group: .waiting, reason: "pergunta no texto")
                }
                return Verdict(group: .ready, reason: "terminou o turno")
            case "failed":
                return Verdict(group: .open, reason: "erro: \(hook.error ?? "?")")
            case "ended":
                if let before = hook.stateBeforeEnd, before == "working" || before == "waiting" {
                    return Verdict(group: .open, reason: "fechada no meio")
                }
                return Verdict(group: .closed, reason: "fechada")
            case "started":
                return Verdict(group: isLive ? .noData : .closed, reason: "aberta, ainda sem prompt")
            default:
                break
            }
        }

        // 3. Only `claude agents`.
        if bstate == "blocked" {
            if let s = started, t - s > staleSeconds {
                return Verdict(group: .open, reason: "background bloqueada há \(Int((t - s) / 86400)) d")
            }
            return Verdict(group: .waiting, reason: "background bloqueada")
        }
        if bstate == "done" { return Verdict(group: .ready, reason: "background concluída") }
        if let b = bstate, b == "failed" || b == "stopped" {
            return Verdict(group: .open, reason: "background \(b)")
        }
        if status == "idle" { return Verdict(group: .noData, reason: "idle, sem dados do hook") }
        return Verdict(group: .noData, reason: "sem sinal")
    }

    static func waitingLabel(_ waitingFor: String?) -> String {
        switch waitingFor {
        case "permission", "permission_prompt": return "permissão"
        case "elicitation_dialog": return "pergunta de um MCP"
        case "agent_needs_input": return "precisa de você"
        default: return waitingFor ?? "esperando"
        }
    }

    // MARK: - Origin and project

    public static func origin(hook: HookOrigin?, agent: AgentEntry?) -> SessionOrigin {
        if hook?.jobDir != nil || agent?.kind == "background" { return .background }
        let entry = hook?.entrypoint?.lowercased() ?? ""
        if entry.contains("desktop") { return .desktop }
        if hook?.bundleId?.lowercased().contains("anthropic") == true { return .desktop }
        if hook?.ancestry?.contains(where: { $0 == "Claude" || $0.hasPrefix("Claude Helper") }) == true {
            return .desktop
        }
        if hook?.termProgram == "vscode" || entry.contains("vscode") { return .vscode }
        if hook?.termProgram != nil || entry == "cli" { return .cli }
        return .unknown
    }

    /// Repository name, so the same repo cloned in several folders groups as one project.
    public static func projectLabel(cwd: String?, fileManager: FileManager = .default) -> String {
        guard let cwd = cwd, !cwd.isEmpty else { return "?" }
        let marker = "/.claude/worktrees/"
        if let range = cwd.range(of: marker) {
            let base = String(cwd[..<range.lowerBound])
            let worktree = cwd[range.upperBound...].split(separator: "/").first.map(String.init) ?? ""
            return "\((base as NSString).lastPathComponent) · worktree \(worktree)"
        }
        var path = cwd
        while !path.isEmpty && path != "/" {
            if fileManager.fileExists(atPath: (path as NSString).appendingPathComponent(".git")) {
                return (path as NSString).lastPathComponent
            }
            path = (path as NSString).deletingLastPathComponent
        }
        return (cwd as NSString).lastPathComponent
    }
}

/// Merges both sources into the ordered queue.
public enum QueueBuilder {
    public static func build(agents: [AgentEntry], hooks: [String: HookState],
                             dismissed: [String: Double], now: Date) -> [QueueItem] {
        var pairs: [String: (agent: AgentEntry?, hook: HookState?)] = [:]
        for agent in agents {
            guard let sid = agent.sessionId ?? agent.id else { continue }
            let entry: AgentEntry? = agent
            pairs[sid] = (agent: entry, hook: hooks[sid])
        }
        for (sid, hook) in hooks where pairs[sid] == nil {
            let state: HookState? = hook
            pairs[sid] = (agent: nil, hook: state)
        }

        var items: [QueueItem] = []
        for (sid, pair) in pairs {
            let agent = pair.agent
            let hook = pair.hook
            let verdict = Classifier.classify(agent: agent, hook: hook, now: now)
            let sinceSeconds = hook?.stateSince ?? hook?.lastEventAt
                ?? agent?.startedAt.map { $0 / 1000 } ?? now.timeIntervalSince1970
            // "Tirar da fila": hidden until the session changes state again.
            // 1 s of slack in case the time is rounded on the way through Date.
            if let dismissedAt = dismissed[sid], dismissedAt + 1 >= sinceSeconds { continue }

            let cwd = agent?.cwd ?? hook?.cwd
            let name = agent?.name ?? hook?.title
                ?? hook?.firstPrompt.map { String($0.prefix(70)) } ?? "(sem nome)"
            items.append(QueueItem(
                id: sid,
                group: verdict.group,
                reason: verdict.reason,
                name: name,
                project: Classifier.projectLabel(cwd: cwd),
                origin: Classifier.origin(hook: hook?.origin, agent: agent),
                appBundleId: hook?.origin?.bundleId,
                since: Date(timeIntervalSince1970: sinceSeconds),
                cwd: cwd,
                backgroundId: agent?.kind == "background" ? agent?.id : nil,
                isLive: agent?.pid != nil || agent?.kind == "background",
                lastMessage: hook?.lastMessage,
                lastPrompt: hook?.lastPrompt,
                asksQuestion: verdict.group == .waiting && agent?.status != "waiting" && hook?.state == "stopped"
            ))
        }

        let order = QueueGroup.allCases
        return items.sorted { a, b in
            let ia = order.firstIndex(of: a.group) ?? 0
            let ib = order.firstIndex(of: b.group) ?? 0
            if ia != ib { return ia < ib }
            // Waiting: the one waiting longest first. Everything else: newest first.
            return a.group == .waiting ? a.since < b.since : a.since > b.since
        }
    }
}
