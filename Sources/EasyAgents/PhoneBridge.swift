import AppKit
import CoreImage.CIFilterBuiltins
import Foundation
import Network
import QueueCore
import SwiftUI

/// Lets the EasyAgents iPhone app follow the queue and act on it, on the local network only.
///
/// A small HTTP server on port 47823, announced over Bonjour as `_easyagents._tcp`, that answers
/// local network addresses only. Every request is signed with the pairing key from the QR code
/// (see `RequestSignature`): the key itself never travels after pairing, and a request seen on
/// the network cannot be replayed. A new key cuts off the phone that had the old one. The Mac
/// stays the hub: the phone reads the state the app already shows and asks the app to send a
/// message or answer a permission. The queue itself still travels as plain HTTP.
@MainActor
final class PhoneBridge: ObservableObject {
    static let port: UInt16 = 47823
    static let serviceType = "_easyagents._tcp"

    @Published private(set) var running = false
    @Published private(set) var error: String?
    @Published private(set) var lastSeen: Date?
    @Published private(set) var deviceName: String?
    @Published private(set) var key: String

    private let store: QueueStore
    private let settings: AppSettings
    private var listener: NWListener?

    init(store: QueueStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
        key = PhoneKeyFile.load() ?? PhoneKeyFile.newKey()
        PhoneKeyFile.save(key)
        if settings.phoneEnabled { start() }
    }

    // MARK: - On and off

    func setEnabled(_ enabled: Bool) {
        settings.phoneEnabled = enabled
        enabled ? start() : stop()
    }

    /// A new key: the phone paired with the old one has to scan again.
    func newKey() {
        key = PhoneKeyFile.newKey()
        PhoneKeyFile.save(key)
        deviceName = nil
        lastSeen = nil
    }

    func start() {
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: Self.port)!)
            listener.service = NWListener.Service(name: Host.current().localizedName ?? "Mac", type: Self.serviceType)
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    // Ignore late callbacks from a listener that was already replaced.
                    guard let self = self, let listener = listener, self.listener === listener else { return }
                    self.update(state)
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.accept(connection) }
            }
            listener.start(queue: .main)
            self.listener = listener
        } catch {
            self.error = error.localizedDescription
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for connection in connections.values { connection.cancel() }
        connections.removeAll()
        running = false
    }

    private func update(_ state: NWListener.State) {
        switch state {
        case .ready:
            running = true
            error = nil
        case .failed(let failure):
            running = false
            error = failure.localizedDescription
            listener?.cancel()
            listener = nil
        case .cancelled:
            running = false
        default:
            break
        }
    }

    // MARK: - Pairing link

    /// What the QR code holds: `easyagents://pair?h=<ip>&p=<port>&n=<Mac name>&k=<key>`.
    var pairingURL: URL? {
        guard let host = LocalAddress.ipv4() else { return nil }
        var parts = URLComponents()
        parts.scheme = "easyagents"
        parts.host = "pair"
        parts.queryItems = [
            URLQueryItem(name: "h", value: host),
            URLQueryItem(name: "p", value: String(Self.port)),
            URLQueryItem(name: "n", value: Host.current().localizedName ?? "Mac"),
            URLQueryItem(name: "k", value: key),
        ]
        return parts.url
    }

    var qrImage: NSImage? {
        guard let text = pairingURL?.absoluteString else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }

    // MARK: - Connections

    /// At most this many at once; each gets this long to send its request.
    static let maxConnections = 8
    static let connectionTimeout: TimeInterval = 10

    private var connections: [ObjectIdentifier: NWConnection] = [:]
    /// Nonces seen recently, so a captured request cannot be sent again.
    private var seenNonces: [String: Date] = [:]

    private func accept(_ connection: NWConnection) {
        guard listener != nil, connections.count < Self.maxConnections, Self.isLocal(connection.endpoint) else {
            connection.cancel()
            return
        }
        let id = ObjectIdentifier(connection)
        connections[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .cancelled, .failed:
                Task { @MainActor in self?.connections[id] = nil }
            default:
                break
            }
        }
        connection.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.connectionTimeout) { [weak connection] in
            connection?.cancel()
        }
        receive(on: connection, buffer: Data())
    }

    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, done, error in
            Task { @MainActor in
                guard let self = self else { return }
                var buffer = buffer
                if let data = data { buffer.append(data) }
                switch HTTPRequest.parse(buffer) {
                case .request(let request):
                    let response = await self.respond(to: request)
                    connection.send(content: response.data, completion: .contentProcessed { _ in connection.cancel() })
                case .invalid:
                    connection.send(content: HTTPResponse.json(["error": "bad request"], status: 400).data,
                                    completion: .contentProcessed { _ in connection.cancel() })
                case .incomplete:
                    if done || error != nil { connection.cancel() } else { self.receive(on: connection, buffer: buffer) }
                }
            }
        }
    }

    /// Only devices on a local network (private, link-local or loopback addresses).
    private static func isLocal(_ endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        switch host {
        case .ipv4(let address): return LocalNetwork.isPrivate(ipv4: [UInt8](address.rawValue))
        case .ipv6(let address): return LocalNetwork.isPrivate(ipv6: [UInt8](address.rawValue))
        default: return false
        }
    }

    // MARK: - Requests

    /// Checks the signature, the clock and that the nonce is new.
    private func isAuthentic(_ request: HTTPRequest) -> Bool {
        guard let signature = request.headers["x-ea-signature"], let nonce = request.headers["x-ea-nonce"],
              !nonce.isEmpty, nonce.count <= 64,
              let time = request.headers["x-ea-time"].flatMap(Int.init) else { return false }
        let now = Date()
        guard abs(now.timeIntervalSince1970 - Double(time)) <= RequestSignature.allowedSkew,
              RequestSignature.isValid(signature, key: key, method: request.method, path: request.path,
                                       time: time, nonce: nonce, body: request.body) else { return false }
        seenNonces = seenNonces.filter { now.timeIntervalSince($0.value) < 2 * RequestSignature.allowedSkew }
        guard seenNonces[nonce] == nil else { return false }
        seenNonces[nonce] = now
        return true
    }

    private func respond(to request: HTTPRequest) async -> HTTPResponse {
        guard settings.phoneEnabled, isAuthentic(request) else {
            return .json(["error": "not paired"], status: 401)
        }
        lastSeen = Date()
        if let name = request.headers["x-device-name"], !name.isEmpty { deviceName = String(name.prefix(60)) }

        switch (request.method, request.path) {
        case ("GET", "/v1/state"):
            return .json(PhoneState.make(store: store, settings: settings))
        case ("POST", "/v1/send"):
            guard let body = request.jsonBody, let id = body["session"] as? String,
                  let text = body["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let item = store.items.first(where: { $0.id == id }) else {
                return .json(["error": "unknown session or empty text"], status: 400)
            }
            let outcome = await store.send(text, to: item)
            if case .failed = outcome {
                return .json(["ok": false, "message": settings.t.sendOutcome(outcome)], status: 502)
            }
            return .json(["ok": true, "message": settings.t.sendOutcome(outcome)])
        case ("POST", "/v1/decide"):
            guard let body = request.jsonBody, let id = body["session"] as? String,
                  let allow = body["allow"] as? Bool,
                  let item = store.items.first(where: { $0.id == id }), let permission = item.permission else {
                return .json(["error": "no permission to answer"], status: 400)
            }
            guard settings.approveFromWidget else {
                return .json(["error": "turn on Allow or deny from the widget on the Mac"], status: 403)
            }
            guard permission.isAnswerable(wait: AppSettings.approvalWaitSeconds) else {
                return .json(["error": "this prompt is answered on the Mac now"], status: 409)
            }
            store.decide(item, allow: allow)
            return .json(["ok": true])
        default:
            return .json(["error": "not found"], status: 404)
        }
    }
}

// MARK: - What the phone sees

/// JSONSerialization takes NSNull, not a missing optional.
private func orNull(_ value: Any?) -> Any { value ?? NSNull() }

/// The queue as the phone shows it: display text is made here, in the app's language.
enum PhoneState {
    @MainActor
    static func make(store: QueueStore, settings: AppSettings) -> [String: Any] {
        let t = settings.t
        let now = Date()
        let items = store.items.filter { QueueGroup.visible.contains($0.group) }.map { item -> [String: Any] in
            var out: [String: Any] = [
                "id": item.id,
                "group": item.group.rawValue,
                "groupTitle": t.groupTitle(item.group),
                "name": item.name,
                "project": item.project,
                "origin": item.origin.label,
                "since": item.since.timeIntervalSince1970,
                "reason": t.reason(item.reason),
                "isLive": item.isLive,
                "asksQuestion": item.asksQuestion,
                "toolCount": item.toolCount,
                "filesChanged": item.filesChanged,
            ]
            out["lastParagraph"] = item.lastParagraph
            out["lastPrompt"] = Text.firstLine(item.lastPrompt)
            out["liveLine"] = item.liveLine
            out["turnStartedAt"] = item.turnStartedAt?.timeIntervalSince1970
            out["contextPercentage"] = item.contextPercentage
            if let activity = item.activity {
                let words = activity.running ? t.activity(activity) : (verb: t("Thinking", "Pensando"), detail: nil)
                out["activity"] = ["verb": words.verb, "detail": orNull(words.detail), "running": activity.running,
                                   "since": activity.startedAt.timeIntervalSince1970]
            }
            if let tasks = item.tasks {
                out["tasks"] = [
                    "done": tasks.done, "total": tasks.total, "position": tasks.position,
                    "steps": tasks.steps.map { ["title": $0.title, "activeTitle": $0.activeTitle,
                                                "state": "\($0.state)"] },
                ]
            }
            if let permission = item.permission {
                out["permission"] = [
                    "tool": orNull(permission.tool), "detail": orNull(permission.detail),
                    "answerable": settings.approveFromWidget
                        && permission.isAnswerable(now: now, wait: AppSettings.approvalWaitSeconds),
                ]
            }
            let canMessage: Bool = {
                if item.group == .waiting && !item.asksQuestion { return false }
                return item.isLive ? item.socketPath != nil : true
            }()
            out["canMessage"] = canMessage
            return out
        }
        var usage: [String: Any] = [:]
        if let five = store.usage?.fiveHour {
            usage["fiveHour"] = ["used": five.usedPercentage, "resetsAt": orNull(five.resetsAt)]
        }
        if let seven = store.usage?.sevenDay {
            usage["sevenDay"] = ["used": seven.usedPercentage, "resetsAt": orNull(seven.resetsAt)]
        }
        return [
            "mac": Host.current().localizedName ?? "Mac",
            "updatedAt": (store.updatedAt ?? now).timeIntervalSince1970,
            "language": settings.language.rawValue,
            "approveFromPhone": settings.approveFromWidget,
            "items": items,
            "usage": usage,
        ]
    }
}

// MARK: - Plumbing

/// `~/.easy-agents/phone.json`, readable by you only.
enum PhoneKeyFile {
    static var url: URL { DataPaths.home.appendingPathComponent("phone.json") }

    static func load() -> String? {
        guard let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return object["key"] as? String
    }

    /// Written readable by you only from the first byte (no window with default permissions).
    static func save(_ key: String) {
        let fm = FileManager.default
        try? fm.createDirectory(at: DataPaths.home, withIntermediateDirectories: true)
        guard let data = try? JSONSerialization.data(withJSONObject: ["key": key]) else { return }
        let temp = DataPaths.home.appendingPathComponent(".phone.json.\(getpid())")
        try? fm.removeItem(at: temp)
        guard fm.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else { return }
        if (try? fm.replaceItemAt(url, withItemAt: temp)) == nil {
            try? fm.moveItem(at: temp, to: url)
        }
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 256 random bits from the system's cryptographic generator, base64url.
    static func newKey() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// The Mac's IPv4 address on the local network (Wi-Fi or Ethernet).
enum LocalAddress {
    static func ipv4() -> String? {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0, let start = first else { return nil }
        defer { freeifaddrs(first) }
        var found: [(String, String)] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = start
        while let entry = cursor {
            defer { cursor = entry.pointee.ifa_next }
            let flags = Int32(entry.pointee.ifa_flags)
            guard let address = entry.pointee.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found.append((String(cString: entry.pointee.ifa_name), String(cString: host)))
        }
        // Wi-Fi or Ethernet first (en0, en1…), then anything else that is not a VPN tunnel.
        return found.first { $0.0.hasPrefix("en") }?.1 ?? found.first { !$0.0.hasPrefix("utun") }?.1
    }
}
