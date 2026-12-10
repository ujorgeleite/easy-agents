import Foundation
import QueueCore

/// The app's settings, kept in UserDefaults. "Approve from the widget" is also written
/// to ~/.easy-agents/settings.json, which the hook reads.
@MainActor
final class AppSettings: ObservableObject {
    private enum Keys {
        static let language = "language"
        static let showUsageInMenuBar = "showUsageInMenuBar"
        static let approveFromWidget = "approveFromWidget"
        static let fetchUsage = "fetchUsageFromAnthropic"
        static let taskStyle = "taskStyle"
        static let phoneEnabled = "phoneEnabled"
    }

    /// The iPhone app can connect over the local network (see PhoneBridge).
    @Published var phoneEnabled: Bool {
        didSet { UserDefaults.standard.set(phoneEnabled, forKey: Keys.phoneEnabled) }
    }

    /// How a working card shows Claude's task list.
    @Published var taskStyle: TaskStyle {
        didSet { UserDefaults.standard.set(taskStyle.rawValue, forKey: Keys.taskStyle) }
    }

    /// Ask Anthropic for the plan usage with Claude Code's sign-in. Needed for Claude Desktop,
    /// which does not run the status line.
    @Published var fetchUsage: Bool {
        didSet { UserDefaults.standard.set(fetchUsage, forKey: Keys.fetchUsage) }
    }

    @Published var language: Language {
        didSet { UserDefaults.standard.set(language.rawValue, forKey: Keys.language) }
    }

    @Published var showUsageInMenuBar: Bool {
        didSet { UserDefaults.standard.set(showUsageInMenuBar, forKey: Keys.showUsageInMenuBar) }
    }

    @Published var approveFromWidget: Bool {
        didSet {
            UserDefaults.standard.set(approveFromWidget, forKey: Keys.approveFromWidget)
            HookSettings(approveFromWidget: approveFromWidget, approvalWaitSeconds: Self.approvalWaitSeconds).save()
        }
    }

    /// How long the hook waits for an answer from the widget before the normal prompt takes over.
    static let approvalWaitSeconds: Double = 55

    init() {
        let defaults = UserDefaults.standard
        language = defaults.string(forKey: Keys.language).flatMap(Language.init(rawValue:)) ?? .systemDefault
        showUsageInMenuBar = defaults.object(forKey: Keys.showUsageInMenuBar) as? Bool ?? true
        approveFromWidget = defaults.bool(forKey: Keys.approveFromWidget)
        fetchUsage = defaults.object(forKey: Keys.fetchUsage) as? Bool ?? true
        phoneEnabled = defaults.bool(forKey: Keys.phoneEnabled)
        taskStyle = defaults.string(forKey: Keys.taskStyle).flatMap(TaskStyle.init(rawValue:)) ?? .trail
        HookSettings(approveFromWidget: approveFromWidget, approvalWaitSeconds: Self.approvalWaitSeconds).save()
    }

    var t: L10n { L10n(lang: language) }
}

/// How a working card shows Claude's task list.
enum TaskStyle: String, CaseIterable, Identifiable {
    /// One dot per step, then the current step and the next one.
    case trail
    /// The current step and the next two, with the finished ones folded into one line.
    case checklist
    /// A small ring with the count, beside the current step and the next one.
    case nowNext
    /// A thin progress bar and the count (the original look).
    case bar

    var id: String { rawValue }

    func name(_ t: L10n) -> String {
        switch self {
        case .trail: return t("Step trail", "Trilho de etapas")
        case .checklist: return t("Checklist", "Checklist")
        case .nowNext: return t("Now and next", "Agora e depois")
        case .bar: return t("Progress bar", "Barra de progresso")
        }
    }
}
