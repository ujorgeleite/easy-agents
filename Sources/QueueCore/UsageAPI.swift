import Foundation

/// Plan usage straight from Anthropic, for sessions that never run the status line.
///
/// Claude Desktop (the Code tab) does not run the status line command, so `usage.json`
/// never gets written there. This asks the same endpoint Claude Code's `/usage` uses, with
/// the sign-in Claude Code already keeps in the Keychain, and writes the answer to
/// `usage.json` in the status line's format, so everything downstream stays the same.
/// The token is only read to make this request: it is never logged, stored or shown.
public enum UsageAPI {
    public static let endpoint = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    /// The Keychain item Claude Code keeps its sign-in in.
    static let keychainService = "Claude Code-credentials"

    public enum Failure: Error, Equatable, Sendable {
        /// No Claude Code sign-in found (not signed in, or signed in with an API key).
        case noToken
        /// The sign-in expired. Claude Code renews it the next time it runs.
        case expiredToken
        /// The server answered with this HTTP status.
        case http(Int)
        /// No connection, or an answer that is not what we expect.
        case unavailable
    }

    /// Reads the token, asks for the usage, and returns it as a snapshot.
    /// When the sign-in expired, has Claude Code renew it first (see `renewSignIn`).
    public static func fetch(now: Date = Date(), timeout: TimeInterval = 15,
                             renew: Bool = true) async -> Result<UsageSnapshot, Failure> {
        var tokenResult = accessToken(now: now)
        if renew, tokenResult == .failure(.expiredToken), renewSignIn() {
            tokenResult = accessToken(now: Date())
        }
        let token: String
        switch tokenResult {
        case .success(let value): token = value
        case .failure(let failure): return .failure(failure)
        }
        var request = URLRequest(url: endpoint, timeoutInterval: timeout)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("EasyAgents", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            // Revoked before its expiry time: renew once and try again.
            if status == 401, renew, renewSignIn() {
                return await fetch(now: Date(), timeout: timeout, renew: false)
            }
            guard status == 200 else { return .failure(.http(status)) }
            guard let snapshot = parse(data, now: now) else { return .failure(.unavailable) }
            return .success(snapshot)
        } catch {
            return .failure(.unavailable)
        }
    }

    // MARK: - Token

    /// Claude Desktop signs its sessions in by itself, so the Keychain token only gets renewed
    /// when the `claude` command line runs. `claude -p /usage` is a local command: Claude Code
    /// renews its own sign-in and asks for the usage, without calling a model. No hooks, and
    /// the session is not saved, so it never shows up in the queue.
    static func renewSignIn() -> Bool {
        let result = ClaudeCLI.run(["-p", "/usage", "--no-session-persistence",
                                    "--settings", #"{"disableAllHooks":true}"#],
                                   timeout: 60, standalone: true)
        return result?.status == 0
    }

    /// The OAuth access token from the Keychain item, or from `~/.claude/.credentials.json`.
    static func accessToken(now: Date) -> Result<String, Failure> {
        // Claude Code keys the item by the macOS user name; older installs may have left
        // a stale item under another account, so try the user's first.
        let sources: [() -> Data?] = [
            { keychainCredentials(account: NSUserName()) },
            { keychainCredentials(account: nil) },
            fileCredentials,
        ]
        var sawExpired = false
        for source in sources {
            guard let data = source() else { continue }
            switch token(fromCredentials: data, now: now) {
            case .success(let token): return .success(token)
            case .failure(.expiredToken): sawExpired = true
            case .failure: continue
            }
        }
        return .failure(sawExpired ? .expiredToken : .noToken)
    }

    /// `{"claudeAiOauth": {"accessToken": "...", "expiresAt": <ms>}}`
    static func token(fromCredentials data: Data, now: Date) -> Result<String, Failure> {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = object["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String, !token.isEmpty else { return .failure(.noToken) }
        if let expires = (oauth["expiresAt"] as? NSNumber)?.doubleValue {
            // Milliseconds since 1970; a minute of margin.
            let seconds = expires > 1e11 ? expires / 1000 : expires
            if seconds < now.timeIntervalSince1970 + 60 { return .failure(.expiredToken) }
        }
        return .success(token)
    }

    /// Asks `security`, which Claude Code itself uses to keep the item, so macOS does not prompt.
    private static func keychainCredentials(account: String?) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", keychainService]
            + (account.map { ["-a", $0] } ?? []) + ["-w"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0, !data.isEmpty else { return nil }
        return data
    }

    private static func fileCredentials() -> Data? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/.credentials.json")
        return try? Data(contentsOf: url)
    }

    // MARK: - Answer

    /// `{"five_hour": {"utilization": 37.0, "resets_at": "2026-12-10T17:00:00.123+00:00"}, "seven_day": {...}}`
    static func parse(_ data: Data, now: Date) -> UsageSnapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard object.keys.contains("five_hour") || object.keys.contains("seven_day") else { return nil }
        return UsageSnapshot(fiveHour: window(object["five_hour"]),
                             sevenDay: window(object["seven_day"]),
                             updatedAt: now.timeIntervalSince1970)
    }

    static func window(_ value: Any?) -> UsageWindow? {
        guard let dict = value as? [String: Any],
              let used = (dict["utilization"] as? NSNumber)?.doubleValue else { return nil }
        let resets: Double?
        if let text = dict["resets_at"] as? String {
            resets = parseDate(text)?.timeIntervalSince1970
        } else {
            resets = (dict["resets_at"] as? NSNumber)?.doubleValue
        }
        return UsageWindow(usedPercentage: used, resetsAt: resets)
    }

    /// ISO 8601 with or without fractional seconds (of any length).
    static func parseDate(_ text: String) -> Date? {
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let date = plain.date(from: text) { return date }
        // Drop the fractional part: the formatter only takes milliseconds.
        if let dot = text.firstIndex(of: ".") {
            let rest = text[text.index(after: dot)...]
            let zone = rest.drop { $0.isNumber }
            if let date = plain.date(from: String(text[..<dot]) + zone) { return date }
        }
        return nil
    }
}

/// Writes `usage.json` and `usage-history.jsonl` the way the status line does.
public enum UsageWriter {
    static let historyEvery: TimeInterval = 300

    public static func save(_ snapshot: UsageSnapshot, source: String) {
        let now = snapshot.updatedAt ?? Date().timeIntervalSince1970
        let previous = (try? Data(contentsOf: DataPaths.usage))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        var historyAt = (previous["history_at"] as? NSNumber)?.doubleValue ?? 0
        let previousFive = ((previous["five_hour"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue
        let previousSeven = ((previous["seven_day"] as? [String: Any])?["used_percentage"] as? NSNumber)?.doubleValue
        let changed = previousFive != snapshot.fiveHour?.usedPercentage
            || previousSeven != snapshot.sevenDay?.usedPercentage

        try? FileManager.default.createDirectory(at: DataPaths.home, withIntermediateDirectories: true)
        if changed || now - historyAt >= historyEvery {
            historyAt = now
            var sample: [String: Any] = ["t": Int(now.rounded())]
            sample["five"] = snapshot.fiveHour?.usedPercentage ?? NSNull()
            sample["five_resets"] = snapshot.fiveHour?.resetsAt ?? NSNull()
            sample["seven"] = snapshot.sevenDay?.usedPercentage ?? NSNull()
            appendLine(sample, to: DataPaths.usageHistory)
        }
        let usage: [String: Any] = [
            "five_hour": dict(snapshot.fiveHour),
            "seven_day": dict(snapshot.sevenDay),
            "updated_at": now,
            "history_at": historyAt,
            "source": source,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: usage) {
            try? data.write(to: DataPaths.usage, options: .atomic)
        }
    }

    private static func dict(_ window: UsageWindow?) -> Any {
        guard let window = window else { return NSNull() }
        return ["used_percentage": window.usedPercentage, "resets_at": window.resetsAt ?? NSNull()] as [String: Any]
    }

    private static func appendLine(_ object: [String: Any], to url: URL) {
        guard var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
        trim(url)
    }

    /// Keeps the history small, like the status line does: the newest half past ~360 KB.
    private static func trim(_ url: URL, maxBytes: Int = 3000 * 120) {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        guard size > maxBytes, let text = TailReader.tail(of: url, maxBytes: maxBytes / 2) else { return }
        try? Data(text.utf8).write(to: url, options: .atomic)
    }
}
