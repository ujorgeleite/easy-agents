import AppKit
import Foundation
import QueueCore

/// Keeps the queue and the plan usage fresh, and pops the widget up when something needs you.
///
/// Hook, status line and usage files are read every 2 s (cheap). `claude agents` runs every
/// 4 s while a session is working (so a permission prompt shows up fast), otherwise every 15 s.
@MainActor
final class QueueStore: ObservableObject {
    @Published private(set) var items: [QueueItem] = []
    @Published private(set) var agentsError: String?
    @Published private(set) var updatedAt: Date?
    @Published private(set) var usage: UsageSnapshot?
    @Published private(set) var pace: UsagePace?
    /// Why the last request for the plan usage failed, if it did.
    @Published private(set) var usageFailure: UsageAPI.Failure?

    let settings: AppSettings

    private var agents: [AgentEntry] = []
    private var lastAgentsLoad = Date.distantPast
    private var refreshing = false
    private var timer: Timer?

    private let popup = PopupController()
    private var seenAlertKeys: Set<String> = []
    private var seenUsageAlerts: Set<String> = []
    private var primed = false
    private var fetchingUsage = false
    private var nextUsageFetch = Date.distantPast

    /// What you typed in a card and did not send yet, by session. Survives the card moving between groups.
    var drafts: [String: String] = [:]

    /// The last thing sent from each card and how it went, by session. Kept here, not in the
    /// card, because sending often moves the card to another group, which rebuilds its field.
    @Published private(set) var sendResults: [String: SendResult] = [:]

    /// The queue panel is on screen: no pop-up on top of it.
    @Published var panelIsOpen = false {
        didSet { if !panelIsOpen { filter = nil } }
    }
    /// The group picked in the summary widget: the panel shows only it. Cleared when the panel closes.
    @Published var filter: QueueGroup?
    /// Called after "Open" so the queue panel can close itself.
    var onOpenSession: (@MainActor () -> Void)?

    static let hookInterval: TimeInterval = 2
    static let agentsInterval: TimeInterval = 15
    static let busyAgentsInterval: TimeInterval = 4
    /// Usage levels that pop up a warning, once per window.
    static let usageAlertLevels: [Double] = [80, 95]
    /// How often to ask Anthropic for the plan usage, and how long to wait after a failure.
    static let usageFetchInterval: TimeInterval = 180
    static let usageRetryInterval: TimeInterval = 600
    /// Usage the status line wrote this recently is fresh enough: no request.
    static let usageFreshFor: TimeInterval = 120

    init(settings: AppSettings) {
        self.settings = settings
        refresh(forceAgents: true)
        timer = Timer.scheduledTimer(withTimeInterval: Self.hookInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var waitingCount: Int { items.filter { $0.group == .waiting }.count }

    /// How Meu querido looks: alert if someone waits on you, happy right after a session
    /// finishes, hammering while sessions work, calm otherwise.
    var mascotMood: Mascot.Mood {
        if waitingCount > 0 { return .alert }
        if items.contains(where: { $0.group == .ready && Date().timeIntervalSince($0.since) < 20 }) { return .happy }
        if items.contains(where: { $0.group == .working }) { return .focus }
        return .calm
    }

    func items(in group: QueueGroup) -> [QueueItem] {
        items.filter { $0.group == group }
    }

    func refresh(forceAgents: Bool = false) {
        guard !refreshing else { return }
        refreshing = true
        let interval = items.contains { $0.group == .working } ? Self.busyAgentsInterval : Self.agentsInterval
        let needAgents = forceAgents || Date().timeIntervalSince(lastAgentsLoad) > interval
        let cachedAgents = agents

        Task.detached(priority: .utility) { [weak self] in
            let now = Date()
            let result: AgentsResult? = needAgents ? AgentsSource.load() : nil
            let entries = result?.entries ?? cachedAgents
            let hooks = HookSource.load(now: now)
            let snapshot = Snapshot(
                built: QueueBuilder.build(
                    agents: entries,
                    hooks: hooks,
                    dismissed: DismissStore.load(),
                    now: now,
                    statusLines: StatusLineSource.load(),
                    liveLines: QueueStore.liveLines(hooks: hooks, agents: entries)
                ),
                usage: UsageSource.load()?.current(now: now),
                history: UsageSource.history()
            )
            await self?.apply(result: result, snapshot: snapshot)
        }
    }

    private struct Snapshot: Sendable {
        let built: [QueueItem]
        let usage: UsageSnapshot?
        let history: [UsageSample]
    }

    /// The last sentence Claude wrote, for each session that is working right now.
    nonisolated private static func liveLines(hooks: [String: HookState], agents: [AgentEntry]) -> [String: String] {
        let busy = Set(agents.filter { $0.status == "busy" || $0.state == "working" }
            .compactMap { $0.sessionId ?? $0.id })
        var lines: [String: String] = [:]
        for (sid, hook) in hooks where hook.state == "working" || busy.contains(sid) {
            guard let path = hook.transcriptPath,
                  let line = TranscriptReader.lastAssistantLine(path: path) else { continue }
            lines[sid] = line
        }
        return lines
    }

    private func apply(result: AgentsResult?, snapshot: Snapshot) {
        if let result = result {
            agents = result.entries
            agentsError = result.error
            lastAgentsLoad = Date()
        }
        if items != snapshot.built { items = snapshot.built }
        if usage != snapshot.usage { usage = snapshot.usage }
        let newPace = UsagePace.estimate(window: snapshot.usage?.fiveHour, samples: snapshot.history)
        if pace != newPace { pace = newPace }
        updatedAt = Date()
        refreshing = false
        popIfSomethingNew(snapshot.built)
        fetchUsageIfDue()
    }

    // MARK: - Plan usage from Anthropic

    /// Claude Desktop does not run the status line, so ask Anthropic for the usage every few
    /// minutes, unless the status line just wrote it.
    private func fetchUsageIfDue() {
        let now = Date()
        guard settings.fetchUsage, !fetchingUsage, now >= nextUsageFetch else { return }
        if let updated = usage?.updatedDate, now.timeIntervalSince(updated) < Self.usageFreshFor {
            nextUsageFetch = updated.addingTimeInterval(Self.usageFreshFor)
            return
        }
        fetchingUsage = true
        Task.detached(priority: .utility) { [weak self] in
            let result = await UsageAPI.fetch()
            if case .success(let snapshot) = result { UsageWriter.save(snapshot, source: "api") }
            await self?.usageFetched(result)
        }
    }

    private func usageFetched(_ result: Result<UsageSnapshot, UsageAPI.Failure>) {
        fetchingUsage = false
        switch result {
        case .success:
            usageFailure = nil
            nextUsageFetch = Date().addingTimeInterval(Self.usageFetchInterval)
            refresh()
        case .failure(let failure):
            usageFailure = failure
            nextUsageFetch = Date().addingTimeInterval(Self.usageRetryInterval)
        }
    }

    func hidePopup() {
        popup.hide()
    }

    func dismiss(_ item: QueueItem) {
        DismissStore.dismiss(item.id, since: item.since)
        items.removeAll { $0.id == item.id }
    }

    // MARK: - Talking to sessions

    /// Sends text to the session off the main thread. The card clears its field as soon as you
    /// send; if sending fails, the text goes back to the draft so the card can put it back.
    func send(_ text: String, to item: QueueItem) async -> MessageSender.Outcome {
        drafts[item.id] = nil
        sendResults[item.id] = SendResult(outcome: nil, message: text)
        let outcome = await Task.detached(priority: .userInitiated) {
            MessageSender.send(text, to: item)
        }.value
        if case .failed = outcome, (drafts[item.id] ?? "").isEmpty {
            drafts[item.id] = text
        }
        let result = SendResult(outcome: outcome, message: text)
        sendResults[item.id] = result
        refresh(forceAgents: true)
        if !result.failed {
            // A success note stays a few seconds; an error stays until the next send.
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if self?.sendResults[item.id] == result { self?.sendResults[item.id] = nil }
            }
        }
        return outcome
    }

    /// Answers a permission prompt. The hook waiting in the session picks it up.
    func decide(_ item: QueueItem, allow: Bool) {
        guard let permission = item.permission else { return }
        PermissionDecision.write(requestId: permission.requestId, allow: allow)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            self?.refresh(forceAgents: true)
        }
    }

    // MARK: - Pop-ups

    private func alertKey(_ item: QueueItem) -> String {
        "\(item.id)|\(item.group.rawValue)|\(Int(item.since.timeIntervalSince1970))"
    }

    /// Pops up for sessions that just started waiting on you or just finished, and when
    /// usage crosses 80% or 95%. Nothing pops for what was already there when the app started.
    private func popIfSomethingNew(_ built: [QueueItem]) {
        let alertable = built.filter { $0.group == .waiting || $0.group == .ready }
        let crossed = usageCrossings()
        if primed && !panelIsOpen {
            let fresh = alertable.filter { !seenAlertKeys.contains(alertKey($0)) }
            let freshUsage = crossed.filter { !seenUsageAlerts.contains($0.key) }
            if !fresh.isEmpty || !freshUsage.isEmpty {
                popup.show(fresh, usageAlert: freshUsage.max { $0.level < $1.level }, store: self)
            }
        }
        seenAlertKeys = Set(alertable.map(alertKey))
        seenUsageAlerts.formUnion(crossed.map(\.key))
        primed = true
    }

    private func usageCrossings() -> [UsageAlert] {
        guard let usage = usage else { return [] }
        var alerts: [UsageAlert] = []
        let windows: [(UsageAlert.Kind, UsageWindow?)] = [(.fiveHour, usage.fiveHour), (.sevenDay, usage.sevenDay)]
        for (kind, window) in windows {
            guard let window = window else { continue }
            for level in Self.usageAlertLevels where window.usedPercentage >= level {
                alerts.append(UsageAlert(kind: kind, level: level, window: window))
            }
        }
        return alerts
    }
}

/// "You reached 80% of the 5-hour limit".
struct UsageAlert: Equatable {
    enum Kind: String { case fiveHour, sevenDay }

    let kind: Kind
    let level: Double
    let window: UsageWindow

    /// Once per level and per window: a new window (new reset time) can alert again.
    var key: String { "\(kind.rawValue)|\(Int(level))|\(Int(window.resetsAt ?? 0))" }
}

/// What happened to the last message sent from a card. `outcome` is nil while it is on its way.
struct SendResult: Equatable {
    let id = UUID()
    let outcome: MessageSender.Outcome?
    let message: String

    var sending: Bool { outcome == nil }
    var failed: Bool {
        if case .failed? = outcome { return true }
        return false
    }
}
