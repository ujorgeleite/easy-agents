import Foundation

public enum DataPaths {
    /// `~/.easy-agents`, or `$EASY_AGENTS_HOME` when set (same rule as the scripts).
    public static var home: URL {
        if let custom = ProcessInfo.processInfo.environment["EASY_AGENTS_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".easy-agents")
    }

    public static var sessions: URL { home.appendingPathComponent("sessions") }
    public static var statusLines: URL { home.appendingPathComponent("status") }
    public static var permissions: URL { home.appendingPathComponent("permissions") }
    public static var usage: URL { home.appendingPathComponent("usage.json") }
    public static var usageHistory: URL { home.appendingPathComponent("usage-history.jsonl") }
    public static var dismissed: URL { home.appendingPathComponent("dismissed.json") }
    public static var settings: URL { home.appendingPathComponent("settings.json") }
}

enum JSONFiles {
    /// Decodes every `*.json` file in a folder, skipping the ones that do not decode.
    static func loadAll<T: Decodable>(_ type: T.Type, in dir: URL) -> [T] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        let decoder = JSONDecoder()
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return try? decoder.decode(T.self, from: data)
        }
    }
}

/// Reads `~/.easy-agents/sessions/*.json`.
public enum HookSource {
    public static func load(days: Double = 3, now: Date = Date()) -> [String: HookState] {
        let cutoff = now.timeIntervalSince1970 - days * 86400
        var result: [String: HookState] = [:]
        for state in JSONFiles.loadAll(HookState.self, in: DataPaths.sessions)
        where (state.lastEventAt ?? 0) >= cutoff {
            result[state.sessionId] = state
        }
        return result
    }
}

/// Reads `~/.easy-agents/status/*.json`, written by the status line.
public enum StatusLineSource {
    private struct File: Decodable {
        let sessionId: String
        let status: SessionStatusLine

        enum CodingKeys: String, CodingKey { case sessionId = "session_id" }

        init(from decoder: Decoder) throws {
            sessionId = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .sessionId)
            status = try SessionStatusLine(from: decoder)
        }
    }

    public static func load() -> [String: SessionStatusLine] {
        var result: [String: SessionStatusLine] = [:]
        for file in JSONFiles.loadAll(File.self, in: DataPaths.statusLines) {
            result[file.sessionId] = file.status
        }
        return result
    }
}

public struct AgentsResult: Sendable {
    public let entries: [AgentEntry]
    public let error: String?
}

/// Finds and runs the `claude` command line.
public enum ClaudeCLI {
    static let candidates = [
        "~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
        "~/.claude/local/claude", "~/.npm-global/bin/claude",
    ]

    /// `$EASY_AGENTS_CLAUDE`, else the first known install path that exists.
    public static func path() -> String? {
        if let custom = ProcessInfo.processInfo.environment["EASY_AGENTS_CLAUDE"], !custom.isEmpty {
            return custom
        }
        for candidate in candidates {
            let path = (candidate as NSString).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    /// Runs `claude <arguments>` and returns its exit status, standard output and standard error.
    /// `standalone` drops the `CLAUDE*`/`ANTHROPIC*` variables a parent session may have passed
    /// down, so the command uses its own sign-in, as if started from a terminal.
    public static func run(_ arguments: [String], in directory: String? = nil,
                           timeout: TimeInterval = 20, standalone: Bool = false) -> (status: Int32, out: Data, err: String)? {
        let process = Process()
        if let path = path() {
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
        } else {
            // Not in a known place: let a login shell find it.
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", "claude " + arguments.map(shellQuote).joined(separator: " ")]
        }
        var env = ProcessInfo.processInfo.environment
        if standalone {
            env = env.filter { key, _ in !key.hasPrefix("CLAUDE") && !key.hasPrefix("ANTHROPIC") }
        }
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", ("~/.local/bin" as NSString).expandingTildeInPath]
        env["PATH"] = (extra + [env["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        process.environment = env
        process.currentDirectoryURL = directory.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        killer.cancel()
        return (process.terminationStatus, data, errText)
    }

    static func shellQuote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Runs `claude agents --json --all`.
public enum AgentsSource {
    public static func load(timeout: TimeInterval = 20) -> AgentsResult {
        guard let result = ClaudeCLI.run(["agents", "--json", "--all"], timeout: timeout) else {
            return AgentsResult(entries: [], error: "claude: could not run")
        }
        guard result.status == 0 else {
            return AgentsResult(entries: [], error: "claude agents: \(result.err.prefix(200))")
        }
        do {
            return AgentsResult(entries: try JSONDecoder().decode([AgentEntry].self, from: result.out), error: nil)
        } catch {
            return AgentsResult(entries: [], error: "claude agents: output is not JSON")
        }
    }
}

/// "Remove from queue": `~/.easy-agents/dismissed.json`, session id -> state time when removed.
public enum DismissStore {
    static let maxEntries = 500

    public static func load() -> [String: Double] {
        guard let data = try? Data(contentsOf: DataPaths.dismissed),
              let map = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
        return map
    }

    public static func dismiss(_ sessionId: String, since: Date) {
        var map = load()
        map[sessionId] = since.timeIntervalSince1970
        // Keep the file small. Do not prune by age: the value is when the session
        // entered its state, which can be months ago (an old blocked session).
        if map.count > maxEntries {
            let keep = map.sorted { $0.value > $1.value }.prefix(maxEntries)
            map = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        try? FileManager.default.createDirectory(at: DataPaths.home, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: DataPaths.dismissed, options: .atomic)
        }
    }
}

/// `~/.easy-agents/settings.json`: the settings the hook reads.
public struct HookSettings: Codable, Sendable, Equatable {
    public var approveFromWidget: Bool
    public var approvalWaitSeconds: Double

    public init(approveFromWidget: Bool, approvalWaitSeconds: Double = 55) {
        self.approveFromWidget = approveFromWidget
        self.approvalWaitSeconds = approvalWaitSeconds
    }

    public func save() {
        try? FileManager.default.createDirectory(at: DataPaths.home, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(self) {
            try? data.write(to: DataPaths.settings, options: .atomic)
        }
    }
}

/// Answers a permission prompt from the widget. The waiting hook picks it up.
public enum PermissionDecision {
    public static func write(requestId: String, allow: Bool) {
        try? FileManager.default.createDirectory(at: DataPaths.permissions, withIntermediateDirectories: true)
        let body = ["behavior": allow ? "allow" : "deny"]
        if let data = try? JSONEncoder().encode(body) {
            try? data.write(to: DataPaths.permissions.appendingPathComponent("\(requestId).json"), options: .atomic)
        }
    }
}
