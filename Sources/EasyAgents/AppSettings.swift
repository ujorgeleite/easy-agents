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
        HookSettings(approveFromWidget: approveFromWidget, approvalWaitSeconds: Self.approvalWaitSeconds).save()
    }

    var t: L10n { L10n(lang: language) }
}
