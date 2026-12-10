import AppKit

/// Menu bar only app: no Dock icon, no main window.
@main
enum EasyAgentsMain {
    static func main() {
        MainActor.assumeIsolated {
            let app = NSApplication.shared
            let delegate = AppDelegate()
            app.delegate = delegate
            app.setActivationPolicy(.accessory)
            withExtendedLifetime(delegate) { app.run() }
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
    }
}
