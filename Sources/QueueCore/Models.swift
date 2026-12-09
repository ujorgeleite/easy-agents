import Foundation

/// The groups of the queue, in display order.
public enum QueueGroup: String, CaseIterable, Sendable {
    case waiting, ready, working, open, noData, closed

    public var title: String {
        switch self {
        case .waiting: return "Esperando você"
        case .ready: return "Pronto"
        case .working: return "Em andamento"
        case .open: return "Em aberto"
        case .noData: return "Sem dados do hook"
        case .closed: return "Fechadas"
        }
    }

    /// Groups shown as widgets in the panel.
    public static let visible: [QueueGroup] = [.waiting, .ready, .working, .open]
}

public enum SessionOrigin: String, Sendable {
    case desktop, cli, vscode, background, unknown

    public var label: String {
        switch self {
        case .desktop: return "Desktop"
        case .cli: return "CLI"
        case .vscode: return "VS Code"
        case .background: return "Background"
        case .unknown: return "?"
        }
    }
}

/// One entry of `claude agents --json --all`.
public struct AgentEntry: Decodable, Sendable, Equatable {
    public var id: String?
    public var sessionId: String?
    public var cwd: String?
    public var kind: String?
    public var startedAt: Double?
    public var name: String?
    public var state: String?
    public var status: String?
    public var waitingFor: String?
    public var pid: Int?
}

/// Where the session was started, as recorded by the hook (`origin` in the session file).
public struct HookOrigin: Decodable, Sendable, Equatable {
    public var entrypoint: String?
    public var bundleId: String?
    public var termProgram: String?
    public var jobDir: String?
    public var ancestry: [String]?

    enum CodingKeys: String, CodingKey {
        case entrypoint = "CLAUDE_CODE_ENTRYPOINT"
        case bundleId = "__CFBundleIdentifier"
        case termProgram = "TERM_PROGRAM"
        case jobDir = "CLAUDE_JOB_DIR"
        case ancestry
    }
}

/// `~/.fila/sessions/<id>.json`, written by `probe/fila_hook.py`.
public struct HookState: Decodable, Sendable, Equatable {
    public var sessionId: String
    public var cwd: String?
    public var state: String?
    public var stateSince: Double?
    public var lastEventAt: Double?
    public var lastMessage: String?
    public var waitingFor: String?
    public var waitingDetail: String?
    public var error: String?
    public var endReason: String?
    public var stateBeforeEnd: String?
    public var firstPrompt: String?
    public var lastPrompt: String?
    public var title: String?
    public var origin: HookOrigin?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case cwd, state
        case stateSince = "state_since"
        case lastEventAt = "last_event_at"
        case lastMessage = "last_message"
        case waitingFor = "waiting_for"
        case waitingDetail = "waiting_detail"
        case error
        case endReason = "end_reason"
        case stateBeforeEnd = "state_before_end"
        case firstPrompt = "first_prompt"
        case lastPrompt = "last_prompt"
        case title, origin
    }
}

/// One row of the queue, ready to display.
public struct QueueItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let group: QueueGroup
    public let reason: String
    public let name: String
    public let project: String
    public let origin: SessionOrigin
    /// Bundle id of the app that hosts the session (Terminal, iTerm, Claude…), if known.
    public let appBundleId: String?
    /// When the session entered its current state. "Tirar da fila" hides the item until this changes.
    public let since: Date
    public let cwd: String?
    /// Short id for `claude attach`, for background sessions.
    public let backgroundId: String?
    /// The session process is running right now.
    public let isLive: Bool
    public let lastMessage: String?
    /// The last prompt you sent, to say what a working session is doing.
    public let lastPrompt: String?
    /// Waiting because the last answer ends with a question (not a permission prompt).
    public let asksQuestion: Bool

    /// The end of the last answer: the question, or the summary of what was done.
    public var lastParagraph: String? {
        guard let message = lastMessage else { return nil }
        let last = Classifier.paragraphs(message).last ?? message
        let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        return trimmed.count > 160 ? "…" + String(trimmed.suffix(160)) : trimmed
    }
}
