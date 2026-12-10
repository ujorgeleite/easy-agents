import AppKit
import QueueCore
import SwiftUI

// MARK: - Panel

struct QueuePanel: View {
    @ObservedObject var store: QueueStore
    @ObservedObject var settings: AppSettings
    /// Called when the content changes height, so the window can follow.
    var onResize: (@MainActor () -> Void)? = nil

    @State private var contentHeight: CGFloat = 420

    private var t: L10n { settings.t }

    private var visibleCount: Int {
        store.items.filter { QueueGroup.visible.contains($0.group) }.count
    }

    /// Never taller than the screen; scrolls past that.
    private var maxHeight: CGFloat {
        ((NSScreen.screens.first ?? NSScreen.main)?.visibleFrame.height ?? 800) - 24
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            column
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                })
        }
        .frame(width: 380 + 2 * QueuePanelController.shadowMargin,
               height: min(contentHeight, maxHeight))
        .onPreferenceChange(ContentHeightKey.self) { height in
            // Newer SDKs run this off the main actor: hop back before touching state.
            Task { @MainActor in
                guard abs(height - contentHeight) > 0.5 else { return }
                contentHeight = height
                onResize?()
            }
        }
        .environmentObject(settings)
        .onAppear { store.refresh(forceAgents: true) }
    }

    /// A column of separate widgets, like the macOS widgets on the desktop.
    private var column: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                header
                if visibleCount == 0 {
                    Text(t("Nothing in the queue right now.", "Nada na fila agora."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                footer
            }
            .padding(12)
            .widgetBackground()

            UsageWidget(usage: store.usage, pace: store.pace, failure: store.usageFailure)
                .padding(12)
                .widgetBackground()

            ForEach(QueueGroup.visible, id: \.self) { group in
                let items = store.items(in: group)
                if !items.isEmpty {
                    GroupWidget(group: group, items: items, store: store)
                }
            }
        }
        .frame(width: 380)
        .padding(QueuePanelController.shadowMargin)
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(t("Agent queue", "Fila de agentes")).font(.system(size: 15, weight: .semibold))
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(subtitle)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            Button { store.refresh(forceAgents: true) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help(t("Refresh", "Atualizar"))
            SettingsMenu(settings: settings)
        }
    }

    private var subtitle: String {
        let time = store.updatedAt.map { t.clock($0) } ?? t("loading…", "carregando…")
        return t("\(visibleCount) in the queue · live · \(time)", "\(visibleCount) na fila · ao vivo · \(time)")
    }

    @ViewBuilder
    private var footer: some View {
        let noData = store.items(in: .noData).count
        if noData > 0 {
            Text(t("\(noData) sessions opened before the hooks, no data yet",
                   "\(noData) sessões abertas antes dos hooks, sem dados ainda"))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        if let error = store.agentsError {
            Text(error)
                .font(.caption2)
                .foregroundStyle(.orange)
                .lineLimit(3)
        }
    }
}

private struct ContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// The gear menu: language, usage in the menu bar, approving from the widget, quit.
struct SettingsMenu: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        let t = settings.t
        Menu {
            Picker(t("Language", "Idioma"), selection: $settings.language) {
                ForEach(Language.allCases) { language in
                    Text(language.displayName).tag(language)
                }
            }
            Toggle(t("Show usage in the menu bar", "Mostrar o uso na barra de menus"),
                   isOn: $settings.showUsageInMenuBar)
            Toggle(t("Fetch plan usage from Anthropic", "Buscar o uso do plano na Anthropic"),
                   isOn: $settings.fetchUsage)
            Toggle(t("Allow or deny permissions from the widget", "Permitir ou negar permissões pelo widget"),
                   isOn: $settings.approveFromWidget)
            Divider()
            Button(t("Quit EasyAgents", "Sair do EasyAgents")) { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.button)
        .buttonStyle(.borderless)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(t("Settings", "Ajustes"))
    }
}

// MARK: - Usage

/// Plan limits: the 5-hour and weekly windows, when they reset, and where the pace leads.
struct UsageWidget: View {
    let usage: UsageSnapshot?
    let pace: UsagePace?
    let failure: UsageAPI.Failure?
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let t = settings.t
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.50percent")
                        .foregroundStyle(.secondary)
                    Text(t("Plan usage", "Uso do plano")).font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if let updated = usage?.updatedDate {
                        Text(t("updated \(t.ago(updated, now: context.date))",
                               "atualizado \(t.ago(updated, now: context.date))"))
                            .font(.caption2)
                            .foregroundStyle(context.date.timeIntervalSince(updated) > 3600 ? Color.orange : Color.secondary)
                    }
                }
                if let usage = usage, usage.fiveHour != nil || usage.sevenDay != nil {
                    if let five = usage.fiveHour {
                        UsageBar(title: t("5-hour limit", "Limite de 5 horas"), window: five,
                                 resetText: resetText(five, now: context.date, weekly: false))
                    }
                    if let seven = usage.sevenDay {
                        UsageBar(title: t("Weekly limit", "Limite semanal"), window: seven,
                                 resetText: resetText(seven, now: context.date, weekly: true))
                    }
                    if let line = paceLine(now: context.date) {
                        Text(line.text)
                            .font(.caption)
                            .foregroundStyle(line.warning ? Color.orange : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text(emptyText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Why there are no numbers yet.
    private var emptyText: String {
        let t = settings.t
        if !settings.fetchUsage {
            return t("Usage shows up after the next answer in a terminal session (Claude Desktop does not run the status line). Turn on \"Fetch plan usage from Anthropic\" in the settings to see it here.",
                     "O uso aparece depois da próxima resposta numa sessão do terminal (o Claude Desktop não roda a status line). Ligue \"Buscar o uso do plano na Anthropic\" nos ajustes para vê-lo aqui.")
        }
        switch failure {
        case .none:
            return t("Fetching the plan usage…", "Buscando o uso do plano…")
        case .noToken?:
            return t("No Claude Code sign-in found. Plan usage needs Claude Code signed in with a Pro or Max plan.",
                     "Nenhum login do Claude Code encontrado. O uso do plano precisa do Claude Code logado num plano Pro ou Max.")
        case .expiredToken?:
            return t("The Claude Code sign-in expired. It renews the next time a session runs.",
                     "O login do Claude Code expirou. Ele renova na próxima vez que uma sessão rodar.")
        case .http(let status)?:
            return t("Anthropic did not return the usage (HTTP \(status)). Trying again in a few minutes.",
                     "A Anthropic não devolveu o uso (HTTP \(status)). Tentando de novo em alguns minutos.")
        case .unavailable?:
            return t("Could not reach Anthropic for the usage. Trying again in a few minutes.",
                     "Não deu para buscar o uso na Anthropic. Tentando de novo em alguns minutos.")
        }
    }

    private func resetText(_ window: UsageWindow, now: Date, weekly: Bool) -> String? {
        let t = settings.t
        guard let reset = window.resetDate else { return nil }
        let when = weekly ? t.dayAndTime(reset) : t.clock(reset)
        return t("resets \(when) · \(t.inTime(reset, now: now))", "renova \(when) · \(t.inTime(reset, now: now))")
    }

    private func paceLine(now: Date) -> (text: String, warning: Bool)? {
        let t = settings.t
        guard let pace = pace else { return nil }
        if pace.beforeReset {
            let at = t.clock(pace.reachesFull)
            var early = ""
            if let reset = usage?.fiveHour?.resetDate {
                let gap = t.duration(reset.timeIntervalSince(pace.reachesFull))
                early = t(", \(gap) before it resets", ", \(gap) antes de renovar")
            }
            return (t("At the pace of the last 30 min, it reaches 100% at \(at)\(early).",
                      "No ritmo da última meia hora, chega a 100% às \(at)\(early)."), true)
        }
        return (t("At this pace it stays under the limit until it resets.",
                  "Nesse ritmo, não chega ao limite antes de renovar."), false)
    }
}

struct UsageBar: View {
    let title: String
    let window: UsageWindow
    let resetText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.caption).fontWeight(.medium)
                Spacer()
                Text("\(Int(window.usedPercentage.rounded()))%")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Self.color(for: window.usedPercentage))
            }
            ProgressView(value: min(1, max(0, window.usedPercentage / 100)))
                .progressViewStyle(.linear)
                .tint(Self.color(for: window.usedPercentage))
            if let resetText = resetText {
                Text(resetText).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    static func color(for percentage: Double) -> Color {
        switch percentage {
        case ..<60: return .green
        case ..<80: return .yellow
        case ..<95: return .orange
        default: return .red
        }
    }
}

// MARK: - Groups

/// One group of the queue, drawn like a macOS widget.
struct GroupWidget: View {
    let group: QueueGroup
    let items: [QueueItem]
    @ObservedObject var store: QueueStore
    @EnvironmentObject var settings: AppSettings

    private let maxRows = 6

    var body: some View {
        let t = settings.t
        let shown = Array(items.prefix(maxRows))
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ZStack {
                    Circle().fill(group.color)
                    Image(systemName: group.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 20, height: 20)
                Text(t.groupTitle(group)).font(.system(size: 13, weight: .semibold))
                Spacer()
                if group == .waiting && items.contains(where: { $0.origin == .desktop }) {
                    Button(t("see in Desktop", "ver no Desktop")) { Actions.openDesktopNeedsInput() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .help(t("Opens Claude Desktop's list of sessions waiting on you",
                                "Abre a lista do Claude Desktop com o que espera você"))
                }
                Text("\(items.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(group.color)
            }
            .padding(.horizontal, 4)
            ForEach(shown) { item in
                ItemRow(item: item, store: store)
            }
            if items.count > maxRows {
                Text(t("and \(items.count - maxRows) more", "e mais \(items.count - maxRows)"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
        .padding(10)
        .widgetBackground(border: group.color.opacity(group == .waiting ? 0.5 : 0.15))
    }
}

extension View {
    /// Frosted glass with rounded corners and a soft shadow: one macOS-style widget.
    func widgetBackground(border: Color = Color.white.opacity(0.12)) -> some View {
        self
            .background(
                VisualEffectBackground()
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
    }
}

// MARK: - One session

/// One session. The whole card opens the session; the buttons and the message field do their own thing.
struct ItemRow: View {
    let item: QueueItem
    @ObservedObject var store: QueueStore
    /// Runs after "Open" or "Remove from queue" (the pop-up uses it to close itself).
    var afterAction: (@MainActor () -> Void)? = nil
    /// Typing in the message field (the pop-up stays up meanwhile).
    var onEditing: (@MainActor (Bool) -> Void)? = nil

    @EnvironmentObject var settings: AppSettings
    @State private var hovering = false

    private var t: L10n { settings.t }

    private var isNew: Bool {
        (item.group == .ready || item.group == .waiting) && Date().timeIntervalSince(item.since) < 120
    }

    /// A message cannot answer a permission prompt, so the field shows everywhere else.
    private var canMessage: Bool {
        if item.group == .waiting && !item.asksQuestion { return false }
        guard item.group != .closed && item.group != .noData else { return false }
        return item.isLive ? item.socketPath != nil : true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.origin.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(item.origin.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    titleBlock
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        LiveDetails(item: item, now: context.date)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { open() }
            .help(t("Open the session", "Abrir a sessão"))

            if item.group == .waiting {
                waitingBox
            }

            if canMessage {
                MessageField(item: item, store: store, onEditing: onEditing)
            }

            HStack(spacing: 6) {
                Button { open() } label: { Label(t("Open", "Abrir"), systemImage: "arrow.up.right") }
                    .buttonStyle(.bordered)
                Button(t("Remove from queue", "Tirar da fila")) { dismiss() }
                    .buttonStyle(.bordered)
            }
            .controlSize(.small)
            .labelStyle(.titleAndIcon)
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.07) : (isNew ? item.group.color.opacity(0.10) : Color.clear))
        )
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
        }
        .onDisappear {
            if hovering { NSCursor.pop(); hovering = false }
        }
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                (Text(item.origin.label).fontWeight(.semibold) + Text(" · \(item.project)"))
                    .lineLimit(1)
                if isNew {
                    Text(t("new", "novo"))
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(item.group.color.opacity(0.22), in: Capsule())
                        .foregroundStyle(item.group.color)
                }
                Spacer(minLength: 4)
                Text(t.ago(item.since))
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(item.name)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)

            if let subtitle = subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
    }

    /// The gray line under the title.
    private var subtitle: String? {
        switch item.group {
        case .waiting:
            return nil
        case .ready:
            return Text.firstLine(item.lastParagraph) ?? t.reason(item.reason)
        case .working:
            if let prompt = Text.firstLine(item.lastPrompt) { return t("Working on: \(prompt)", "Trabalhando em: \(prompt)") }
            return t.reason(item.reason)
        default:
            return t.reason(item.reason)
        }
    }

    /// The question, or the exact permission asked, with Allow / Deny when that is turned on.
    private var waitingBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if item.asksQuestion, let question = item.lastParagraph {
                    (Text(t("Question: ", "Pergunta: ")).fontWeight(.semibold) + Text(question))
                } else if let permission = item.permission {
                    (Text(t("Permission: ", "Permissão: ")).fontWeight(.semibold)
                        + Text([permission.tool, permission.detail].compactMap { $0 }.joined(separator: " · ")))
                } else {
                    Text(t.reason(item.reason))
                }
            }
            .font(.caption)
            .lineLimit(4)
            .textSelection(.enabled)

            if let permission = item.permission, settings.approveFromWidget {
                PermissionButtons(item: item, permission: permission, store: store)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    private func open() {
        Actions.open(item)
        afterAction?()
        store.onOpenSession?()
    }

    private func dismiss() {
        store.dismiss(item)
        afterAction?()
    }
}

/// The parts of a card that change by the second: what Claude is doing, task progress,
/// its last sentence, counters, and a warning when the session goes quiet.
struct LiveDetails: View {
    let item: QueueItem
    let now: Date
    @EnvironmentObject var settings: AppSettings

    private var t: L10n { settings.t }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if item.group == .working {
                activityLine
                if let tasks = item.tasks {
                    taskLine(tasks)
                }
                if let line = item.liveLine {
                    Text("“\(line)”")
                        .font(.caption)
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                if item.isQuiet(now: now), let last = item.lastEventAt {
                    Label(t("No activity for \(t.duration(now.timeIntervalSince(last)))",
                            "Sem atividade há \(t.duration(now.timeIntervalSince(last)))"),
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if let stats = statsLine {
                Text(stats)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var activityLine: some View {
        if let activity = item.activity {
            let running = activity.running
            let words: (verb: String, detail: String?) =
                running ? t.activity(activity) : (verb: t("Thinking", "Pensando"), detail: nil)
            let since = running ? activity.startedAt : (activity.endedAt ?? item.lastEventAt ?? activity.startedAt)
            HStack(spacing: 5) {
                Circle()
                    .fill(running ? Color.blue : Color.secondary)
                    .frame(width: 6, height: 6)
                (Text(words.verb).fontWeight(.medium)
                    + Text(words.detail.map { " " + $0 } ?? "").foregroundStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Text(t.duration(now.timeIntervalSince(since)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.caption)
        } else if item.tasks == nil {
            ProgressView()
                .progressViewStyle(.linear)
                .controlSize(.mini)
        }
    }

    private func taskLine(_ tasks: TaskProgress) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ProgressView(value: tasks.fraction)
                .progressViewStyle(.linear)
                .controlSize(.mini)
                .tint(.blue)
            Text(t("\(tasks.done) of \(tasks.total) tasks", "\(tasks.done) de \(tasks.total) tarefas")
                 + (tasks.current.map { " · \($0)" } ?? ""))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// "12 min · 34 actions · 6 files · ctx 62%". Working: the turn so far. Ready: how the turn went.
    private var statsLine: String? {
        var parts: [String] = []
        switch item.group {
        case .working:
            if let started = item.turnStartedAt { parts.append("⏱ " + t.duration(now.timeIntervalSince(started))) }
            if item.toolCount > 0 { parts.append(t.count(item.toolCount, "action", "actions", "ação", "ações")) }
            if item.filesChanged > 0 { parts.append(t.count(item.filesChanged, "file", "files", "arquivo", "arquivos")) }
            if item.subagents > 0 {
                parts.append(t.count(item.subagents, "subagent", "subagents", "subagente", "subagentes"))
            }
        case .ready:
            if let duration = item.turnDuration { parts.append(t("took \(t.duration(duration))", "levou \(t.duration(duration))")) }
            if item.filesChanged > 0 { parts.append(t.count(item.filesChanged, "file", "files", "arquivo", "arquivos")) }
            if let added = item.linesAdded, let removed = item.linesRemoved, added + removed > 0 {
                parts.append("+\(added) −\(removed)")
            }
        default:
            break
        }
        if item.group == .working || item.group == .ready || item.group == .waiting,
           let context = item.contextPercentage {
            parts.append("ctx \(Int(context.rounded()))%")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Allow / Deny for a permission prompt, while the hook in the session still waits for it.
struct PermissionButtons: View {
    let item: QueueItem
    let permission: PendingPermission
    @ObservedObject var store: QueueStore
    @EnvironmentObject var settings: AppSettings
    @State private var answered: Bool?

    var body: some View {
        let t = settings.t
        TimelineView(.periodic(from: .now, by: 1)) { context in
            if let allowed = answered {
                Text(allowed ? t("Allowed from the widget ✓", "Permitido pelo widget ✓")
                             : t("Denied from the widget", "Negado pelo widget"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if permission.isAnswerable(now: context.date, wait: AppSettings.approvalWaitSeconds) {
                HStack(spacing: 6) {
                    Button(t("Allow", "Permitir")) { answer(true) }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                    Button(t("Deny", "Negar")) { answer(false) }
                        .buttonStyle(.bordered)
                    Spacer()
                    if let asked = permission.askedAt {
                        let left = max(0, Int(AppSettings.approvalWaitSeconds - context.date.timeIntervalSince(asked)))
                        Text("\(left) s")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .controlSize(.small)
            } else {
                Text(t("Answer it in the session.", "Responda na sessão."))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func answer(_ allow: Bool) {
        answered = allow
        store.decide(item, allow: allow)
    }
}

/// Type a prompt, an answer, or a note for a session that is working.
struct MessageField: View {
    let item: QueueItem
    @ObservedObject var store: QueueStore
    var onEditing: (@MainActor (Bool) -> Void)?

    @EnvironmentObject var settings: AppSettings
    @State private var text = ""
    @State private var sending = false
    @State private var feedback: (text: String, isError: Bool)?
    @FocusState private var focused: Bool

    private var t: L10n { settings.t }

    private var placeholder: String {
        if !item.isLive { return t("Continue it in the background…", "Continuar em background…") }
        if item.asksQuestion { return t("Answer Claude…", "Responder ao Claude…") }
        if item.group == .working {
            return t("Note for Claude (read between steps)…", "Recado pro Claude (lido entre passos)…")
        }
        return t("Next prompt…", "Próximo prompt…")
    }

    private var canSend: Bool {
        !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .focused($focused)
                    .onSubmit(send)
                Button(action: send) {
                    Image(systemName: sending ? "ellipsis.circle" : "arrow.up.circle.fill")
                        .font(.system(size: 17))
                }
                .buttonStyle(.borderless)
                .disabled(!canSend)
                .help(t("Send", "Enviar"))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            if let feedback = feedback {
                Text(feedback.text)
                    .font(.caption2)
                    .foregroundStyle(feedback.isError ? Color.orange : Color.secondary)
                    .lineLimit(2)
            }
        }
        .onAppear { text = store.drafts[item.id] ?? "" }
        .onChange(of: text) { _, newValue in store.drafts[item.id] = newValue.isEmpty ? nil : newValue }
        .onChange(of: focused) { _, isFocused in onEditing?(isFocused) }
    }

    private func send() {
        guard canSend else { return }
        let message = text
        sending = true
        feedback = nil
        Task { @MainActor in
            let outcome = await store.send(message, to: item)
            sending = false
            if case .failed = outcome {
                feedback = (t.sendOutcome(outcome), true)
            } else {
                text = ""
                feedback = (t.sendOutcome(outcome), false)
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                if feedback?.isError == false { feedback = nil }
            }
        }
    }
}

// MARK: - Helpers

extension Text {
    /// The first non-empty line, cut at 140 characters.
    static func firstLine(_ text: String?) -> String? {
        guard let text = text else { return nil }
        let line = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let line = line else { return nil }
        return line.count > 140 ? String(line.prefix(140)) + "…" : line
    }
}

extension QueueGroup {
    var color: Color {
        switch self {
        case .waiting: return .orange
        case .ready: return .green
        case .working: return .blue
        case .open: return .gray
        case .noData, .closed: return .secondary
        }
    }

    var symbol: String {
        switch self {
        case .waiting: return "hourglass"
        case .ready: return "checkmark"
        case .working: return "arrow.triangle.2.circlepath"
        case .open: return "pause.fill"
        case .noData, .closed: return "questionmark"
        }
    }
}

extension SessionOrigin {
    var symbol: String {
        switch self {
        case .desktop: return "desktopcomputer"
        case .cli: return "terminal"
        case .vscode: return "chevron.left.forwardslash.chevron.right"
        case .background: return "moon.zzz"
        case .unknown: return "questionmark"
        }
    }

    var tint: Color {
        switch self {
        case .desktop: return Color(red: 0.77, green: 0.38, blue: 0.25)
        case .cli: return Color(white: 0.28)
        case .vscode: return .blue
        case .background: return .purple
        case .unknown: return .gray
        }
    }
}
