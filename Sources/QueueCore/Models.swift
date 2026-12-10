import Foundation

/// The groups of the queue, in display order.
public enum QueueGroup: String, CaseIterable, Sendable {
    case waiting, ready, working, open, noData, closed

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

/// Why a session is in its group. The app turns it into text in the chosen language.
public enum Reason: Sendable, Equatable {
    case openPrompt(String)                  // `claude agents`: waitingFor
    case workingNow
    case waiting(kind: String?, detail: String)
    case staleWaiting(days: Int, detail: String)
    case turnRunning
    case stoppedMidTurn
    case asksQuestion
    case staleQuestion(days: Int)
    case finished
    case failed(String)
    case closedMidTurn
    case closed
    case startedNoPrompt
    case backgroundBlocked
    case backgroundBlockedFor(days: Int)
    case backgroundDone
    case backgroundEnded(String)
    case idleNoData
    case noSignal
}

// MARK: - Inputs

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

/// Where the session was started, as recorded by the hook.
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

public struct HookActivity: Decodable, Sendable, Equatable {
    public var tool: String?
    public var detail: String?
    public var startedAt: Double?
    public var running: Bool?
    public var endedAt: Double?

    enum CodingKeys: String, CodingKey {
        case tool, detail, running
        case startedAt = "started_at"
        case endedAt = "ended_at"
    }
}

public struct HookTurn: Decodable, Sendable, Equatable {
    public var startedAt: Double?
    public var toolCount: Int?
    public var files: [String]?
    public var subagents: Int?
    public var endedAt: Double?
    public var duration: Double?

    enum CodingKeys: String, CodingKey {
        case files, subagents, duration
        case startedAt = "started_at"
        case toolCount = "tool_count"
        case endedAt = "ended_at"
    }
}

public struct HookTask: Decodable, Sendable, Equatable {
    public var id: String?
    public var subject: String?
    public var status: String?
    public var activeForm: String?

    enum CodingKeys: String, CodingKey {
        case id, subject, status
        case activeForm = "active_form"
    }
}

public struct HookPermission: Decodable, Sendable, Equatable {
    public var id: String?
    public var tool: String?
    public var detail: String?
    public var at: Double?
}

/// `~/.easy-agents/sessions/<id>.json`, written by `scripts/hook.py`.
public struct HookState: Decodable, Sendable, Equatable {
    public var sessionId: String
    public var cwd: String?
    public var transcriptPath: String?
    public var socket: String?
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
    public var activity: HookActivity?
    public var turn: HookTurn?
    public var tasks: [HookTask]?
    public var permission: HookPermission?

    enum CodingKeys: String, CodingKey {
        case sessionId = "session_id"
        case cwd, socket, state, error, title, origin, activity, turn, tasks, permission
        case transcriptPath = "transcript_path"
        case stateSince = "state_since"
        case lastEventAt = "last_event_at"
        case lastMessage = "last_message"
        case waitingFor = "waiting_for"
        case waitingDetail = "waiting_detail"
        case endReason = "end_reason"
        case stateBeforeEnd = "state_before_end"
        case firstPrompt = "first_prompt"
        case lastPrompt = "last_prompt"
    }
}

/// `~/.easy-agents/status/<id>.json`, written by `scripts/statusline.py`.
public struct SessionStatusLine: Decodable, Sendable, Equatable {
    public var contextPercentage: Double?
    public var model: String?
    public var linesAdded: Int?
    public var linesRemoved: Int?
    public var updatedAt: Double?

    enum CodingKeys: String, CodingKey {
        case model
        case contextPercentage = "context_percentage"
        case linesAdded = "lines_added"
        case linesRemoved = "lines_removed"
        case updatedAt = "updated_at"
    }
}

// MARK: - Output

/// What the session is doing right now (or did last), from the tool hooks.
public struct Activity: Sendable, Equatable {
    public let tool: String
    public let detail: String?
    public let startedAt: Date
    public let running: Bool
    public let endedAt: Date?
}

/// One step of Claude's task list.
public struct TaskStep: Sendable, Equatable {
    public enum State: Sendable, Equatable { case done, current, pending }

    public let title: String
    /// The "-ing" form Claude gave for while it runs, else the title.
    public let activeTitle: String
    public let state: State

    public init(title: String, activeTitle: String? = nil, state: State) {
        self.title = title
        self.activeTitle = activeTitle ?? title
        self.state = state
    }
}

/// Progress through Claude's own task list.
public struct TaskProgress: Sendable, Equatable {
    public let done: Int
    public let total: Int
    /// The task in progress, in its "-ing" form when Claude gave one.
    public let current: String?
    /// Every step, in Claude's order.
    public let steps: [TaskStep]

    public init(done: Int, total: Int, current: String?, steps: [TaskStep] = []) {
        self.done = done
        self.total = total
        self.current = current
        self.steps = steps
    }

    public var fraction: Double { total > 0 ? Double(done) / Double(total) : 0 }

    /// 1-based position of the step in progress, else of the next one to do.
    public var position: Int {
        if let index = steps.firstIndex(where: { $0.state == .current }) { return index + 1 }
        return min(done + 1, total)
    }

    /// The first step still to do after the one in progress.
    public var next: TaskStep? {
        let start = steps.firstIndex(where: { $0.state == .current }).map { $0 + 1 } ?? 0
        return steps[start...].first { $0.state == .pending }
    }

    public var finished: Bool { total > 0 && done == total }
}

/// A permission prompt the widget can answer.
public struct PendingPermission: Sendable, Equatable {
    public let requestId: String
    public let tool: String?
    public let detail: String?
    public let askedAt: Date?

    /// The hook still waits for an answer from the widget (it gives up after `wait` seconds).
    public func isAnswerable(now: Date = Date(), wait: TimeInterval) -> Bool {
        guard let asked = askedAt else { return false }
        return now.timeIntervalSince(asked) < wait - 2
    }
}

/// One row of the queue, ready to display.
public struct QueueItem: Identifiable, Sendable, Equatable {
    public let id: String
    public let group: QueueGroup
    public let reason: Reason
    public let name: String
    public let project: String
    public let origin: SessionOrigin
    /// Bundle id of the app that hosts the session (Terminal, iTerm, Claude…), if known.
    public let appBundleId: String?
    /// When the session entered its current state. "Remove from queue" hides it until this changes.
    public let since: Date
    public let cwd: String?
    /// Short id for `claude attach`, for background sessions.
    public let backgroundId: String?
    /// The session process is running right now.
    public let isLive: Bool
    public let lastMessage: String?
    public let lastPrompt: String?
    /// Waiting because the last answer ends with a question (not a permission prompt).
    public let asksQuestion: Bool

    // Live progress
    public let activity: Activity?
    public let tasks: TaskProgress?
    public let turnStartedAt: Date?
    public let turnDuration: Double?
    public let toolCount: Int
    public let filesChanged: Int
    public let subagents: Int
    public let lastEventAt: Date?
    /// The end of what Claude is writing in this turn, read from the transcript.
    public let liveLine: String?

    // From the status line
    public let contextPercentage: Double?
    public let model: String?
    public let linesAdded: Int?
    public let linesRemoved: Int?

    // Talking to the session
    public let socketPath: String?
    public let transcriptPath: String?
    public let permission: PendingPermission?

    /// The end of the last answer: the question, or the summary of what was done.
    public var lastParagraph: String? {
        guard let message = lastMessage else { return nil }
        let last = Classifier.paragraphs(message).last ?? message
        let trimmed = last.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        return trimmed.count > 220 ? "…" + String(trimmed.suffix(220)) : trimmed
    }

    /// Working, but nothing happened for a while and no tool is running.
    public func isQuiet(now: Date = Date(), after seconds: TimeInterval = 180) -> Bool {
        guard group == .working, activity?.running != true, let last = lastEventAt else { return false }
        return now.timeIntervalSince(last) > seconds
    }
}
