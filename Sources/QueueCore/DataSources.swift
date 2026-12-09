import Foundation

public enum FilaPaths {
    /// `~/.fila`, or `$FILA_HOME` when set (same rule as the hook).
    public static var home: URL {
        if let custom = ProcessInfo.processInfo.environment["FILA_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".fila")
    }
}

/// Reads `~/.fila/sessions/*.json`.
public enum HookSource {
    public static func load(days: Double = 3, now: Date = Date()) -> [String: HookState] {
        let dir = FilaPaths.home.appendingPathComponent("sessions")
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return [:]
        }
        let cutoff = now.timeIntervalSince1970 - days * 86400
        let decoder = JSONDecoder()
        var result: [String: HookState] = [:]
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let state = try? decoder.decode(HookState.self, from: data) else { continue }
            if (state.lastEventAt ?? 0) >= cutoff { result[state.sessionId] = state }
        }
        return result
    }
}

public struct AgentsResult: Sendable {
    public let entries: [AgentEntry]
    public let error: String?
}

/// Runs `claude agents --json --all`.
public enum AgentsSource {
    static let candidates = [
        "~/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
        "~/.claude/local/claude", "~/.npm-global/bin/claude",
    ]

    /// `$EASY_AGENTS_CLAUDE`, else the first known install path that exists.
    public static func claudePath() -> String? {
        if let custom = ProcessInfo.processInfo.environment["EASY_AGENTS_CLAUDE"], !custom.isEmpty {
            return custom
        }
        for candidate in candidates {
            let path = (candidate as NSString).expandingTildeInPath
            if FileManager.default.isExecutableFile(atPath: path) { return path }
        }
        return nil
    }

    public static func load(timeout: TimeInterval = 20) -> AgentsResult {
        let process = Process()
        if let path = claudePath() {
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = ["agents", "--json", "--all"]
        } else {
            // Not in a known place: let a login shell find it.
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", "claude agents --json --all"]
        }
        var env = ProcessInfo.processInfo.environment
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", ("~/.local/bin" as NSString).expandingTildeInPath]
        env["PATH"] = (extra + [env["PATH"] ?? "/usr/bin:/bin"]).joined(separator: ":")
        process.environment = env
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return AgentsResult(entries: [], error: "não consegui rodar o claude: \(error.localizedDescription)")
        }
        let killer = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        killer.cancel()

        guard process.terminationStatus == 0 else {
            let message = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return AgentsResult(entries: [], error: "claude agents falhou: \(message.prefix(200))")
        }
        do {
            return AgentsResult(entries: try JSONDecoder().decode([AgentEntry].self, from: data), error: nil)
        } catch {
            return AgentsResult(entries: [], error: "a saída do claude agents não é JSON")
        }
    }
}

/// "Tirar da fila": `~/.fila/dismissed.json`, session id -> state time when dismissed.
public enum DismissStore {
    static var url: URL { FilaPaths.home.appendingPathComponent("dismissed.json") }

    public static func load() -> [String: Double] {
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: Double].self, from: data) else { return [:] }
        return map
    }

    static let maxEntries = 500

    public static func dismiss(_ sessionId: String, since: Date) {
        var map = load()
        map[sessionId] = since.timeIntervalSince1970
        // Keep the file small. Do not prune by age: the value is when the session
        // entered its state, which can be months ago (an old blocked session).
        if map.count > maxEntries {
            let keep = map.sorted { $0.value > $1.value }.prefix(maxEntries)
            map = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        try? FileManager.default.createDirectory(at: FilaPaths.home, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

public enum Format {
    public static func age(since: Date, now: Date = Date()) -> String {
        let seconds = max(0, now.timeIntervalSince(since))
        if seconds < 60 { return "agora" }
        if seconds < 3600 { return "há \(Int(seconds / 60)) min" }
        if seconds < 86400 { return "há \(Int(seconds / 3600)) h" }
        return "há \(Int(seconds / 86400)) d"
    }
}
