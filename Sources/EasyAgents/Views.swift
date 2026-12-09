import AppKit
import QueueCore
import SwiftUI

struct QueuePanel: View {
    @ObservedObject var store: QueueStore

    private var visibleCount: Int {
        store.items.filter { QueueGroup.visible.contains($0.group) }.count
    }

    var body: some View {
        // A column of separate widgets, like the macOS widgets on the desktop.
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                header
                if visibleCount == 0 {
                    Text("Nada na fila agora.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                footer
            }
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
        .onAppear { store.refresh(forceAgents: true) }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Fila de agentes").font(.system(size: 15, weight: .semibold))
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
                .help("Atualizar")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .buttonStyle(.borderless)
                .help("Sair do EasyAgents")
        }
    }

    private var subtitle: String {
        let time = store.updatedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "carregando…"
        return "\(visibleCount) na fila · ao vivo · \(time)"
    }

    @ViewBuilder
    private var footer: some View {
        let noData = store.items(in: .noData).count
        if noData > 0 {
            Text("\(noData) sessões abertas antes dos hooks, sem dados ainda")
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

/// One group of the queue, drawn like a macOS widget.
struct GroupWidget: View {
    let group: QueueGroup
    let items: [QueueItem]
    @ObservedObject var store: QueueStore

    private let maxRows = 6

    var body: some View {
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
                Text(group.title).font(.system(size: 13, weight: .semibold))
                Spacer()
                if group == .waiting && items.contains(where: { $0.origin == .desktop }) {
                    Button("ver no Desktop") { Actions.openDesktopNeedsInput() }
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .help("Abre a lista do Claude Desktop com o que espera você")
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
                Text("e mais \(items.count - maxRows)")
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

/// One session. The whole card opens the session; the buttons do their own thing.
struct ItemRow: View {
    let item: QueueItem
    @ObservedObject var store: QueueStore
    /// Runs after "Abrir" or "Tirar da fila" (the pop-up uses it to close itself).
    var afterAction: (@MainActor () -> Void)? = nil

    @State private var hovering = false

    private var isNew: Bool {
        (item.group == .ready || item.group == .waiting) && Date().timeIntervalSince(item.since) < 120
    }

    /// The gray line under the title.
    private var subtitle: String? {
        switch item.group {
        case .waiting:
            return item.asksQuestion ? nil : item.reason
        case .ready:
            return firstLine(item.lastParagraph) ?? item.reason
        case .working:
            if let prompt = firstLine(item.lastPrompt) { return "Trabalhando em: \(prompt)" }
            return item.reason
        default:
            return item.reason
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.origin.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(item.origin.tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        (Text(item.origin.label).fontWeight(.semibold) + Text(" · \(item.project)"))
                            .lineLimit(1)
                        if isNew {
                            Text("novo")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(item.group.color.opacity(0.22), in: Capsule())
                                .foregroundStyle(item.group.color)
                        }
                        Spacer(minLength: 4)
                        Text(Format.age(since: item.since))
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
                    if item.group == .working {
                        ProgressView()
                            .progressViewStyle(.linear)
                            .controlSize(.mini)
                            .padding(.top, 3)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { open() }
            .help("Abrir a sessão")

            if item.group == .waiting {
                Group {
                    if item.asksQuestion, let question = item.lastParagraph {
                        (Text("Pergunta: ").fontWeight(.semibold) + Text(question))
                    } else {
                        (Text("Permissão: ").fontWeight(.semibold) + Text("pedido aberto na sessão"))
                    }
                }
                .font(.caption)
                .lineLimit(3)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { open() }
            }

            HStack(spacing: 6) {
                if item.group == .waiting {
                    Button { open() } label: { Label("Abrir", systemImage: "arrow.up.right") }
                        .buttonStyle(.borderedProminent)
                        .tint(.orange)
                } else {
                    Button { open() } label: { Label("Abrir", systemImage: "arrow.up.right") }
                        .buttonStyle(.bordered)
                }
                Button("Tirar da fila") { dismiss() }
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

    private func open() {
        Actions.open(item)
        afterAction?()
        store.onOpenSession?()
    }

    private func dismiss() {
        store.dismiss(item)
        afterAction?()
    }

    private func firstLine(_ text: String?) -> String? {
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
