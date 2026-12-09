import AppKit
import QueueCore

/// "Abrir": takes you to where the session lives.
enum Actions {
    static let claudeDesktopBundleId = "com.anthropic.claudefordesktop"

    static func open(_ item: QueueItem) {
        // Background session: attach to it in a new Terminal window.
        if item.origin == .background, let id = item.backgroundId {
            runInTerminal("claude attach \(id)")
            return
        }
        // Desktop session: open that exact session in Claude Desktop, or at least
        // bring Desktop forward if the link stops working.
        if item.origin == .desktop {
            if openDesktopSession(item.id) { return }
            if activate(bundleId: claudeDesktopBundleId) { return }
        }
        // Still open in a terminal: bring that app forward.
        if item.isLive {
            if let bundleId = item.appBundleId, activate(bundleId: bundleId) { return }
            activate(bundleId: "com.apple.Terminal")
            return
        }
        // Closed: resume it in a new Terminal window.
        let dir = item.cwd ?? NSHomeDirectory()
        runInTerminal("cd \(shellQuote(dir)) && claude --resume \(item.id)")
    }

    /// `claude://resume?session=<id>`: undocumented Claude Desktop route, tested on
    /// 2026-12-10. It may change with a Desktop update, so callers keep a fallback.
    static func openDesktopSession(_ sessionId: String) -> Bool {
        var components = URLComponents()
        components.scheme = "claude"
        components.host = "resume"
        components.queryItems = [URLQueryItem(name: "session", value: sessionId)]
        guard let url = components.url else { return false }
        return NSWorkspace.shared.open(url)
    }

    /// `claude://code/needs-input`: Claude Desktop's own list of sessions waiting on you (undocumented).
    static func openDesktopNeedsInput() {
        if let url = URL(string: "claude://code/needs-input"), NSWorkspace.shared.open(url) { return }
        activate(bundleId: claudeDesktopBundleId)
    }

    @discardableResult
    static func activate(bundleId: String) -> Bool {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) else { return false }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    static func runInTerminal(_ command: String) {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        tell application "Terminal"
            activate
            do script "\(escaped)"
        end tell
        """
        var error: NSDictionary?
        _ = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error = error {
            NSLog("EasyAgents: Terminal script failed: \(error)")
        }
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
