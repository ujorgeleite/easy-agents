import AppKit
import Foundation
import QueueCore

/// Keeps the queue fresh and pops the widget up when something new needs you.
/// Hook files are read every 2 s (cheap). `claude agents` runs every 4 s while
/// a session is working (so a permission prompt shows up fast), otherwise every 15 s.
@MainActor
final class QueueStore: ObservableObject {
    @Published private(set) var items: [QueueItem] = []
    @Published private(set) var agentsError: String?
    @Published private(set) var updatedAt: Date?

    private var agents: [AgentEntry] = []
    private var lastAgentsLoad = Date.distantPast
    private var refreshing = false
    private var timer: Timer?

    private let popup = PopupController()
    private var seenAlertKeys: Set<String> = []
    private var primed = false

    /// The queue panel is on screen: no pop-up on top of it.
    var panelIsOpen = false
    /// Called after "Abrir" so the queue panel can close itself.
    var onOpenSession: (@MainActor () -> Void)?

    static let hookInterval: TimeInterval = 2
    static let agentsInterval: TimeInterval = 15
    static let busyAgentsInterval: TimeInterval = 4

    init() {
        refresh(forceAgents: true)
        timer = Timer.scheduledTimer(withTimeInterval: Self.hookInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    var waitingCount: Int { items.filter { $0.group == .waiting }.count }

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
            let result: AgentsResult? = needAgents ? AgentsSource.load() : nil
            let hooks = HookSource.load()
            let dismissed = DismissStore.load()
            let entries = result?.entries ?? cachedAgents
            let built = QueueBuilder.build(agents: entries, hooks: hooks, dismissed: dismissed, now: Date())
            await self?.apply(result: result, built: built)
        }
    }

    private func apply(result: AgentsResult?, built: [QueueItem]) {
        if let result = result {
            agents = result.entries
            agentsError = result.error
            lastAgentsLoad = Date()
        }
        if items != built { items = built }
        updatedAt = Date()
        refreshing = false
        popIfSomethingNew(built)
    }

    func hidePopup() {
        popup.hide()
    }

    func dismiss(_ item: QueueItem) {
        DismissStore.dismiss(item.id, since: item.since)
        items.removeAll { $0.id == item.id }
    }

    // MARK: - Pop-up

    private func alertKey(_ item: QueueItem) -> String {
        "\(item.id)|\(item.group.rawValue)|\(Int(item.since.timeIntervalSince1970))"
    }

    /// Pops up for sessions that just started waiting on you or just finished.
    /// Nothing pops for what was already there when the app started.
    private func popIfSomethingNew(_ built: [QueueItem]) {
        let alertable = built.filter { $0.group == .waiting || $0.group == .ready }
        if primed {
            let fresh = alertable.filter { !seenAlertKeys.contains(alertKey($0)) }
            if !fresh.isEmpty && !panelIsOpen { popup.show(fresh, store: self) }
        }
        seenAlertKeys = Set(alertable.map(alertKey))
        primed = true
    }
}
