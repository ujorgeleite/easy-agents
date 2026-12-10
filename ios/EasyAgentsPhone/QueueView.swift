import SwiftUI

/// The queue: the Mac's status, plan usage, count tiles that filter, and a card per session.
struct QueueView: View {
    @EnvironmentObject var connection: MacConnection

    private var items: [SessionItem] { connection.state?.items ?? [] }

    private var shown: [SessionItem] {
        items.filter { connection.filter == nil || $0.group == connection.filter }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let problem = connection.problem {
                    Label(problem, systemImage: "wifi.exclamationmark")
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }
                tiles
                if connection.state != nil && shown.isEmpty {
                    Text(connection.filter == nil
                         ? L("All quiet: no session needs you.", "Tudo tranquilo: nenhuma sessão precisa de você.")
                         : L("Nothing here now.", "Nada aqui agora."))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                }
                ForEach(QueueGroups.order, id: \.self) { group in
                    let inGroup = shown.filter { $0.group == group }
                    if !inGroup.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(inGroup[0].groupTitle)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(QueueGroups.color(group))
                            ForEach(inGroup) { item in
                                NavigationLink(value: item.id) { SessionCard(item: item) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(red: 0.055, green: 0.063, blue: 0.075))
        .refreshable { await connection.refresh() }
        .navigationTitle(L("Queue", "Fila"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(role: .destructive) { connection.unpair() } label: {
                        Label(L("Unpair this Mac", "Desparear este Mac"), systemImage: "link.badge.minus")
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
    }

    /// Meu querido mirrors the queue: alert if someone waits, hammering while sessions work.
    private var mood: Mascot.Mood {
        if items.contains(where: { $0.group == "waiting" }) { return .alert }
        if items.contains(where: { $0.group == "working" }) { return .focus }
        return .calm
    }

    private var header: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(alignment: .bottom) {
                Mascot(mood: mood)
                    .frame(width: 48, height: 48)
                    .padding(.bottom, -4)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Circle().fill(connection.isOnline ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                            .opacity(connection.isOnline && Int(context.date.timeIntervalSince1970) % 2 == 1 ? 0.4 : 1)
                            .animation(.easeInOut(duration: 0.9), value: Int(context.date.timeIntervalSince1970))
                        Text(connection.state?.mac ?? connection.pairing?.macName ?? "Mac")
                            .font(.subheadline.weight(.semibold))
                    }
                    Text(connection.isOnline ? L("live", "ao vivo")
                         : connection.lastSuccess.map { L("offline · last seen ", "offline · visto ") + TimeText.ago($0) }
                            ?? L("connecting…", "conectando…"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let five = connection.state?.usage?.fiveHour {
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(L("5 hours", "5 horas") + (five.resetsAt.map {
                            " · " + L("resets ", "renova ") + TimeText.clock(Date(timeIntervalSince1970: $0)) } ?? ""))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ProgressView(value: min(1, five.used / 100))
                            .tint(five.used >= 95 ? .red : five.used >= 80 ? .orange : .blue)
                            .frame(width: 110)
                        Text(L("\(Int(five.used.rounded()))% of the limit", "\(Int(five.used.rounded()))% do limite"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.blue)
                    }
                }
            }
        }
    }

    private var tiles: some View {
        HStack(spacing: 8) {
            ForEach(QueueGroups.tiles, id: \.self) { group in
                let count = items.filter { $0.group == group }.count
                let selected = connection.filter == group
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { connection.filter = selected ? nil : group }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack {
                            Text("\(count)")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
                                .foregroundStyle(count > 0 || selected ? QueueGroups.color(group) : .secondary)
                            Spacer()
                            if selected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(QueueGroups.color(group))
                            }
                        }
                        Text(QueueGroups.shortTitle(group))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(QueueGroups.color(group).opacity(selected ? 0.26 : (count > 0 ? 0.13 : 0.04)),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(QueueGroups.color(group).opacity(selected ? 0.75 : (count > 0 ? 0.3 : 0)),
                                      lineWidth: selected ? 1.5 : 1))
                    .opacity(connection.filter != nil && !selected ? 0.5 : 1)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// One session in the queue.
struct SessionCard: View {
    let item: SessionItem

    var body: some View {
        let color = QueueGroups.color(item.group)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Text(item.origin).fontWeight(.semibold).foregroundStyle(.primary.opacity(0.85))
                Text("· \(item.project)").lineLimit(1)
                Spacer()
                Text(TimeText.ago(item.sinceDate)).foregroundStyle(color)
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(item.name)
                .font(.headline)
                .lineLimit(2)

            switch item.group {
            case "waiting":
                waitingLine
            case "working":
                if let activity = item.activity {
                    HStack(spacing: 6) {
                        Circle().fill(activity.running ? Color.blue : Color.secondary).frame(width: 6, height: 6)
                        Text(activity.verb).fontWeight(.medium)
                        if let detail = activity.detail { Text(detail).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    .font(.caption)
                }
                if let tasks = item.tasks, !tasks.steps.isEmpty {
                    StepTrail(steps: tasks.steps)
                    (Text(L("Step \(tasks.position) of \(tasks.total)", "Etapa \(tasks.position) de \(tasks.total)"))
                        .fontWeight(.semibold).foregroundColor(.blue)
                     + Text(tasks.current.map { " · " + $0.activeTitle } ?? ""))
                        .font(.caption)
                        .lineLimit(2)
                }
            default:
                if let text = item.lastParagraph ?? item.liveLine {
                    Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.106, green: 0.118, blue: 0.141), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(color.opacity(item.group == "waiting" ? 0.55 : 0.25), lineWidth: 1))
    }

    @ViewBuilder
    private var waitingLine: some View {
        if let permission = item.permission {
            (Text(L("Wants to run: ", "Quer rodar: ")).fontWeight(.semibold)
             + Text([permission.tool, permission.detail].compactMap { $0 }.joined(separator: " · ")))
                .font(.subheadline)
                .foregroundStyle(Color.orange.opacity(0.9))
                .lineLimit(3)
        } else {
            Text(item.lastParagraph ?? item.reason)
                .font(.subheadline)
                .foregroundStyle(Color.orange.opacity(0.9))
                .lineLimit(3)
        }
    }
}

/// One dot per step: green done, pulsing blue in progress, hollow to do. Dashes past 12 steps.
struct StepTrail: View {
    let steps: [SessionItem.Step]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let pulse = Int(context.date.timeIntervalSince1970) % 2 == 0
            HStack(spacing: steps.count > 12 ? 2 : 0) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    if steps.count > 12 {
                        Capsule().fill(color(step)).frame(maxWidth: .infinity)
                            .frame(height: step.state == "current" ? 5 : 3)
                            .opacity(step.state == "current" && !pulse ? 0.45 : 1)
                    } else {
                        if index > 0 {
                            Rectangle()
                                .fill(steps[index - 1].state == "done" && step.state == "done"
                                      ? Color.green : Color.white.opacity(0.16))
                                .frame(height: 2)
                        }
                        dot(step, pulse: pulse)
                    }
                }
            }
            .frame(height: 14)
            .animation(.easeInOut(duration: 0.9), value: pulse)
        }
    }

    private func color(_ step: SessionItem.Step) -> Color {
        step.state == "done" ? .green : step.state == "current" ? .blue : Color.white.opacity(0.2)
    }

    @ViewBuilder
    private func dot(_ step: SessionItem.Step, pulse: Bool) -> some View {
        switch step.state {
        case "done":
            Circle().fill(Color.green).frame(width: 9, height: 9)
        case "current":
            Circle().strokeBorder(Color.blue, lineWidth: 2.5)
                .background(Circle().fill(Color.blue.opacity(0.2)))
                .frame(width: 14, height: 14)
                .opacity(pulse ? 1 : 0.45)
        default:
            Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.5).frame(width: 9, height: 9)
        }
    }
}
