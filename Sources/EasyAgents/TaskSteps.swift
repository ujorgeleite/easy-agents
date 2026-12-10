import QueueCore
import SwiftUI

/// Claude's task list in a working card, in the style picked in the gear menu.
struct TaskStepsView: View {
    let tasks: TaskProgress
    let style: TaskStyle
    /// Ticks every second: drives the pulse of the step in progress.
    let now: Date
    @EnvironmentObject var settings: AppSettings

    private var pulse: Bool { Int(now.timeIntervalSince1970) % 2 == 0 }

    var body: some View {
        // Without the list (older hook data) only the bar has something to show.
        switch tasks.steps.isEmpty ? .bar : style {
        case .trail:
            TrailSteps(tasks: tasks, pulse: pulse).stepsBox()
        case .checklist:
            ChecklistSteps(tasks: tasks, pulse: pulse).stepsBox()
        case .nowNext:
            NowNextSteps(tasks: tasks).stepsBox()
        case .bar:
            BarSteps(tasks: tasks)
        }
    }
}

private extension View {
    func stepsBox() -> some View {
        padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// The step in progress, or "all done", in bold; the next step below it.
private struct CurrentAndNext: View {
    let tasks: TaskProgress
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let t = settings.t
        VStack(alignment: .leading, spacing: 1) {
            if let current = tasks.steps.first(where: { $0.state == .current }) {
                Text(current.activeTitle)
                    .font(.system(size: 12, weight: .semibold))
                    .lineLimit(2)
            } else if tasks.finished {
                Text(t("All \(tasks.total) steps done", "As \(tasks.total) etapas prontas"))
                    .font(.system(size: 12, weight: .semibold))
            }
            if let next = tasks.next {
                Text(t("Next: \(next.title)", "Depois: \(next.title)"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Step trail

/// One dot per step (dashes past 12 steps), then "Step 5 of 8", the current step and the next.
private struct TrailSteps: View {
    let tasks: TaskProgress
    let pulse: Bool
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let t = settings.t
        VStack(alignment: .leading, spacing: 6) {
            StepTrail(steps: tasks.steps, pulse: pulse)
            VStack(alignment: .leading, spacing: 1) {
                Text(tasks.finished
                     ? t("\(tasks.total) of \(tasks.total) done", "\(tasks.total) de \(tasks.total) prontas")
                     : t("Step \(tasks.position) of \(tasks.total)", "Etapa \(tasks.position) de \(tasks.total)"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tasks.finished ? Color.green : Color.blue)
                CurrentAndNext(tasks: tasks)
            }
        }
    }
}

private struct StepTrail: View {
    let steps: [TaskStep]
    let pulse: Bool

    var body: some View {
        Group {
            if steps.count > 12 {
                HStack(spacing: 2) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                        Capsule()
                            .fill(color(step))
                            .frame(maxWidth: .infinity)
                            .frame(height: step.state == .current ? 5 : 3)
                            .opacity(step.state == .current && !pulse ? 0.45 : 1)
                            .help(step.title)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                        if index > 0 {
                            Rectangle()
                                .fill(steps[index - 1].state == .done && step.state == .done
                                      ? Color.green : Color.primary.opacity(0.15))
                                .frame(height: 2)
                        }
                        dot(step)
                    }
                }
            }
        }
        .frame(height: 12)
        .animation(.easeInOut(duration: 0.9), value: pulse)
    }

    private func color(_ step: TaskStep) -> Color {
        switch step.state {
        case .done: return .green
        case .current: return .blue
        case .pending: return Color.primary.opacity(0.18)
        }
    }

    @ViewBuilder
    private func dot(_ step: TaskStep) -> some View {
        switch step.state {
        case .done:
            Circle().fill(Color.green)
                .frame(width: 8, height: 8)
                .help(step.title)
        case .current:
            Circle().strokeBorder(Color.blue, lineWidth: 2.5)
                .background(Circle().fill(Color.blue.opacity(0.18)))
                .frame(width: 12, height: 12)
                .opacity(pulse ? 1 : 0.45)
                .help(step.title)
        case .pending:
            Circle().strokeBorder(Color.secondary.opacity(0.8), lineWidth: 1.5)
                .frame(width: 8, height: 8)
                .help(step.title)
        }
    }
}

// MARK: - Checklist

/// "✓ 4 done" (opens on click), the step in progress, the next two, and "+ 1 more".
private struct ChecklistSteps: View {
    let tasks: TaskProgress
    let pulse: Bool
    @EnvironmentObject var settings: AppSettings
    @State private var showDone = false

    private static let upcoming = 2

    var body: some View {
        let t = settings.t
        let done = tasks.steps.filter { $0.state == .done }
        let current = tasks.steps.filter { $0.state == .current }
        let pending = tasks.steps.filter { $0.state == .pending }
        let shown = Array(pending.prefix(Self.upcoming))

        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                if done.isEmpty {
                    Text(t.count(tasks.total, "step", "steps", "etapa", "etapas"))
                        .foregroundStyle(.secondary)
                } else {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { showDone.toggle() }
                    } label: {
                        HStack(spacing: 5) {
                            checkmark
                            Text(t.count(done.count, "done", "done", "concluída", "concluídas"))
                            Image(systemName: showDone ? "chevron.down" : "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                        }
                        .foregroundStyle(Color.green)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(showDone ? t("Hide the finished steps", "Esconder as etapas prontas")
                                   : t("Show the finished steps", "Mostrar as etapas prontas"))
                }
                Spacer(minLength: 4)
                Text(t("\(tasks.position) of \(tasks.total)", "\(tasks.position) de \(tasks.total)"))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 11, weight: .medium))

            if showDone {
                ForEach(Array(done.enumerated()), id: \.offset) { _, step in
                    row(step.title, style: .secondary) { checkmark }
                }
            }
            ForEach(Array(current.enumerated()), id: \.offset) { _, step in
                row(step.activeTitle, style: .primary, weight: .semibold) {
                    Circle().strokeBorder(Color.blue, lineWidth: 2.2)
                        .background(Circle().fill(Color.blue.opacity(0.18)))
                        .frame(width: 10, height: 10)
                        .opacity(pulse ? 1 : 0.45)
                        .animation(.easeInOut(duration: 0.9), value: pulse)
                }
            }
            ForEach(Array(shown.enumerated()), id: \.offset) { _, step in
                row(step.title, style: .secondary) {
                    Circle().strokeBorder(Color.secondary.opacity(0.8), lineWidth: 1.3)
                        .frame(width: 10, height: 10)
                }
            }
            if pending.count > shown.count {
                Text(t("+ \(pending.count - shown.count) more", "+ \(pending.count - shown.count) depois"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 17)
            }
        }
    }

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.green)
            .frame(width: 12)
    }

    private func row<Icon: View>(_ text: String, style: HierarchicalShapeStyle, weight: Font.Weight = .regular,
                                 @ViewBuilder icon: () -> Icon) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            icon().frame(width: 12)
            Text(text)
                .font(.system(size: 11.5, weight: weight))
                .foregroundStyle(style)
                .lineLimit(weight == .semibold ? 2 : 1)
        }
    }
}

// MARK: - Now and next

/// A ring with "4/8" beside the step in progress and the next one.
private struct NowNextSteps: View {
    let tasks: TaskProgress

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: tasks.fraction)
                    .stroke(Color.green, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text("\(tasks.done)/\(tasks.total)")
                    .font(.system(size: 9, weight: .bold))
                    .monospacedDigit()
            }
            .frame(width: 30, height: 30)
            CurrentAndNext(tasks: tasks)
        }
    }
}

// MARK: - Progress bar

/// A thin bar and "4 of 8 tasks · current step": the original look.
private struct BarSteps: View {
    let tasks: TaskProgress
    @EnvironmentObject var settings: AppSettings

    var body: some View {
        let t = settings.t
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
}
