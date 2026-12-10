import Foundation

/// One plan limit window: how much is used and when it resets.
public struct UsageWindow: Decodable, Sendable, Equatable {
    public var usedPercentage: Double
    public var resetsAt: Double?

    public var resetDate: Date? { resetsAt.map { Date(timeIntervalSince1970: $0) } }

    public init(usedPercentage: Double, resetsAt: Double?) {
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
    }

    enum CodingKeys: String, CodingKey {
        case usedPercentage = "used_percentage"
        case resetsAt = "resets_at"
    }
}

/// `~/.easy-agents/usage.json`, written by the status line.
public struct UsageSnapshot: Decodable, Sendable, Equatable {
    public var fiveHour: UsageWindow?
    public var sevenDay: UsageWindow?
    public var updatedAt: Double?

    public var updatedDate: Date? { updatedAt.map { Date(timeIntervalSince1970: $0) } }

    public init(fiveHour: UsageWindow?, sevenDay: UsageWindow?, updatedAt: Double?) {
        self.fiveHour = fiveHour
        self.sevenDay = sevenDay
        self.updatedAt = updatedAt
    }

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
        case updatedAt = "updated_at"
    }

    /// A window that has already reset is out of date: drop it.
    public func current(now: Date = Date()) -> UsageSnapshot {
        var copy = self
        if let reset = fiveHour?.resetsAt, reset < now.timeIntervalSince1970 { copy.fiveHour = nil }
        if let reset = sevenDay?.resetsAt, reset < now.timeIntervalSince1970 { copy.sevenDay = nil }
        return copy
    }
}

/// One line of `~/.easy-agents/usage-history.jsonl`.
public struct UsageSample: Decodable, Sendable, Equatable {
    public var t: Double
    public var five: Double?
    public var fiveResets: Double?

    enum CodingKeys: String, CodingKey {
        case t, five
        case fiveResets = "five_resets"
    }
}

/// Where the 5-hour window is heading at the current pace.
public struct UsagePace: Sendable, Equatable {
    /// Percentage points per hour.
    public let perHour: Double
    /// When the window would reach 100% at this pace.
    public let reachesFull: Date
    /// True when that happens before the window resets.
    public let beforeReset: Bool

    /// Linear pace over the last `lookback` seconds of the current window.
    /// Nil when there is too little data or usage is not going up.
    public static func estimate(window: UsageWindow?, samples: [UsageSample], now: Date = Date(),
                                lookback: TimeInterval = 1800, minSpan: TimeInterval = 300) -> UsagePace? {
        guard let window = window else { return nil }
        let cutoff = now.timeIntervalSince1970 - lookback
        let relevant = samples.filter { sample in
            guard sample.t >= cutoff, sample.five != nil else { return false }
            // Same window only: a reset in between would fake a negative pace.
            if let a = sample.fiveResets, let b = window.resetsAt { return abs(a - b) < 120 }
            return true
        }
        guard let first = relevant.first, let last = relevant.last,
              let p0 = first.five, let p1 = last.five, last.t - first.t >= minSpan else { return nil }
        let perSecond = (p1 - p0) / (last.t - first.t)
        guard perSecond > 0 else { return nil }
        let remaining = max(0, 100 - window.usedPercentage)
        let full = now.addingTimeInterval(remaining / perSecond)
        let beforeReset = window.resetsAt.map { full.timeIntervalSince1970 < $0 } ?? true
        return UsagePace(perHour: perSecond * 3600, reachesFull: full, beforeReset: beforeReset)
    }
}

public enum UsageSource {
    public static func load() -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: DataPaths.usage) else { return nil }
        return try? JSONDecoder().decode(UsageSnapshot.self, from: data)
    }

    /// The last `maxBytes` of the usage history.
    public static func history(maxBytes: Int = 64 * 1024) -> [UsageSample] {
        guard let text = TailReader.tail(of: DataPaths.usageHistory, maxBytes: maxBytes) else { return [] }
        let decoder = JSONDecoder()
        return text.split(separator: "\n").compactMap { line in
            try? decoder.decode(UsageSample.self, from: Data(line.utf8))
        }
    }
}

/// Reads the end of a file without loading all of it.
enum TailReader {
    static func tail(of url: URL, maxBytes: Int) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > UInt64(maxBytes) ? size - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: start)
        guard let data = try? handle.readToEnd() else { return nil }
        var text = String(decoding: data, as: UTF8.self)
        // Drop a partial first line.
        if start > 0, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
    }
}

/// The end of what Claude is writing in a session, from its transcript.
public enum TranscriptReader {
    /// The last sentence of the newest assistant text in the transcript, or nil.
    public static func lastAssistantLine(path: String, maxBytes: Int = 128 * 1024) -> String? {
        guard let text = TailReader.tail(of: URL(fileURLWithPath: path), maxBytes: maxBytes) else { return nil }
        for line in text.split(separator: "\n").reversed() {
            guard line.contains("\"assistant\""),
                  let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  object["type"] as? String == "assistant",
                  let message = object["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { continue }
            let texts = content.compactMap { block -> String? in
                block["type"] as? String == "text" ? block["text"] as? String : nil
            }
            let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if joined.isEmpty { continue }
            return lastSentence(of: joined)
        }
        return nil
    }

    static func lastSentence(of text: String, maxLength: Int = 180) -> String {
        let lastParagraph = Classifier.paragraphs(text).last ?? text
        let flat = lastParagraph.replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.count <= maxLength { return flat }
        return "…" + String(flat.suffix(maxLength))
    }
}
