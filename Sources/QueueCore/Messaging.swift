import Foundation

/// Sends text to a Claude Code session, as the next prompt or as a note mid-turn.
///
/// Live sessions: through the session's inbox socket (Claude Code's cross-session
/// messaging, local only). Claude reads the message between tool calls, or starts a new
/// turn with it when the session is idle. Claude is told it came from another session,
/// not typed by you, so it cannot approve permissions and slash commands do not run.
///
/// Closed or background sessions with no socket: `claude --bg --resume <id> "<text>"`.
public enum MessageSender {
    public enum Outcome: Sendable, Equatable {
        case delivered
        case resumedInBackground
        case failed(String)
    }

    /// Name shown to the receiving Claude as the sender.
    public static let senderName = "EasyAgents"

    public static func send(_ text: String, to item: QueueItem) -> Outcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failed("empty") }
        if item.isLive, let socket = item.socketPath {
            // `/status` shows the address as "uds:<path>"; the hook records the bare path.
            let path = socket.hasPrefix("uds:") ? String(socket.dropFirst(4)) : socket
            return sendToSocket(trimmed, path: path)
        }
        if !item.isLive {
            return resume(sessionId: item.id, text: trimmed, cwd: item.cwd)
        }
        return .failed("no inbox socket for this session yet (it reports one after its next turn)")
    }

    /// The JSON line written to the inbox socket: a stream-json user message, the format
    /// Claude Code documents for its inbox (`{"type":"user","message":{...}}`).
    /// `scripts/send.py` uses the same format.
    public static func wireLine(text: String) -> String {
        let body: [String: Any] = ["type": "user", "message": ["role": "user", "content": text]]
        return jsonLine(body)
    }

    /// Optional first line, when the session asks for its token.
    public static func authLine(token: String) -> String {
        jsonLine(["type": "auth", "token": token])
    }

    static func jsonLine(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    public static func sendToSocket(_ text: String, path: String, token: String? = nil) -> Outcome {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return .failed("socket() failed") }
        defer { close(fd) }

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else { return .failed("socket path too long") }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            pointer.withMemoryRebound(to: UInt8.self, capacity: capacity) { buffer in
                for (index, byte) in bytes.enumerated() { buffer[index] = byte }
                buffer[bytes.count] = 0
            }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            return .failed("could not connect to the session (is it still open?)")
        }

        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let payload = (token.map(authLine(token:)) ?? "") + wireLine(text: text)
        let line = Array(payload.utf8)
        var sent = 0
        while sent < line.count {
            let n = line[sent...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            guard n > 0 else { return .failed("write failed") }
            sent += n
        }
        // The session may answer with a line. An error says so; silence means accepted.
        var reply = [UInt8](repeating: 0, count: 512)
        let n = read(fd, &reply, reply.count)
        if n > 0 {
            let answer = String(decoding: reply[0..<n], as: UTF8.self)
            if looksLikeRefusal(answer) { return .failed(String(answer.prefix(160))) }
        }
        return .delivered
        #else
        return .failed("sockets are only supported on macOS")
        #endif
    }

    static func looksLikeRefusal(_ answer: String) -> Bool {
        let text = answer.lowercased()
        return ["error", "unauthor", "denied", "invalid", "refus", "forbidden"].contains { text.contains($0) }
    }

    /// `claude --bg --resume <id> "<text>"`: continues the conversation in the background.
    public static func resume(sessionId: String, text: String, cwd: String?) -> Outcome {
        guard let result = ClaudeCLI.run(["--bg", "--resume", sessionId, text], in: cwd, timeout: 30) else {
            return .failed("could not run claude")
        }
        return result.status == 0 ? .resumedInBackground : .failed(String(result.err.prefix(160)))
    }
}
