import AppKit
import QueueCore

/// Menu bar only app: no Dock icon, no main window.
@main
enum EasyAgentsMain {
    static func main() {
        if CommandLine.arguments.contains("--fetch-usage") {
            exit(fetchUsageOnce())
        }
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
        }
    }

    /// `EasyAgents --fetch-usage`: asks Anthropic for the plan usage once, writes usage.json
    /// and prints the numbers (never the token). Used by `make doctor`.
    private static func fetchUsageOnce() -> Int32 {
        let done = DispatchSemaphore(value: 0)
        nonisolated(unsafe) var result: Result<UsageSnapshot, UsageAPI.Failure> = .failure(.unavailable)
        Task.detached {
            result = await UsageAPI.fetch()
            done.signal()
        }
        done.wait()
        switch result {
        case .success(let snapshot):
            UsageWriter.save(snapshot, source: "api")
            let clock = DateFormatter()
            clock.dateFormat = "EEE HH:mm"
            func describe(_ name: String, _ window: UsageWindow?) -> String {
                guard let window = window else { return "\(name) -" }
                let reset = window.resetDate.map { " (resets \(clock.string(from: $0)))" } ?? ""
                return "\(name) \(Int(window.usedPercentage.rounded()))%\(reset)"
            }
            print("ok: " + describe("5h", snapshot.fiveHour) + " · " + describe("7d", snapshot.sevenDay))
            return 0
        case .failure(let failure):
            print("failed: \(failure)")
            return 1
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: AppSettings?
    private var store: QueueStore?
    private var statusBar: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let settings = AppSettings()
        let store = QueueStore(settings: settings)
        self.settings = settings
        self.store = store
        statusBar = StatusBarController(store: store, settings: settings)
        PhonePairingWindow.bridge = PhoneBridge(store: store, settings: settings)
    }
}
