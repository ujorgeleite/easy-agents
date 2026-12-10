import Foundation
import Network
import Security
import UIKit

/// What the QR code on the Mac holds: `easyagents://pair?h=<ip>&p=<port>&n=<Mac name>&k=<key>`.
struct Pairing: Codable, Equatable {
    var host: String
    var port: Int
    var macName: String
    var key: String

    init?(url: URL) {
        guard url.scheme == "easyagents", url.host == "pair",
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Only a Mac on the local network: a link can't point the phone anywhere else.
        guard let host = value("h"), LocalNetwork.isPrivate(host: host),
              let key = value("k"), key.count >= 32 else { return nil }
        let port = Int(value("p") ?? "") ?? 47823
        guard (1024...65535).contains(port) else { return nil }
        self.host = host
        self.port = port
        self.macName = value("n") ?? "Mac"
        self.key = key
    }

    var baseURL: URL? { URL(string: "http://\(host):\(port)") }
}

/// The pairing lives in the Keychain, on this device only.
enum PairingStore {
    private static let service = "dev.easyagents.phone.pairing"

    static func load() -> Pairing? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Pairing.self, from: data)
    }

    static func save(_ pairing: Pairing) {
        clear()
        guard let data = try? JSONEncoder().encode(pairing) else { return }
        let item: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecValueData as String: data,
                                   kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(item as CFDictionary, nil)
    }

    static func clear() {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service] as CFDictionary)
    }
}

/// Talks to EasyAgents on the Mac: reads the queue every 2 s while the app is open, and asks
/// the Mac to send a message or answer a permission.
@MainActor
final class MacConnection: ObservableObject {
    @Published private(set) var pairing: Pairing? = PairingStore.load()
    @Published private(set) var state: MacState?
    @Published private(set) var lastSuccess: Date?
    @Published private(set) var problem: String?
    @Published var filter: String?
    /// A pairing link opened from outside the app, waiting for the user to confirm it.
    @Published var pendingPairing: Pairing?

    private var loop: Task<Void, Never>?
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 6
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    var isOnline: Bool { lastSuccess.map { Date().timeIntervalSince($0) < 10 } ?? false }

    /// A link opened from outside (the Camera, a message): ask before pairing.
    func offer(_ url: URL) {
        pendingPairing = Pairing(url: url)
    }

    func confirmPendingPairing() {
        guard let pairing = pendingPairing else { return }
        pendingPairing = nil
        apply(pairing)
    }

    /// From inside the app (the scanner or a pasted link): the user is pairing right now.
    @discardableResult
    func pair(with url: URL) -> Bool {
        guard let pairing = Pairing(url: url) else { return false }
        apply(pairing)
        return true
    }

    private func apply(_ pairing: Pairing) {
        PairingStore.save(pairing)
        self.pairing = pairing
        state = nil
        problem = nil
        lastSuccess = nil
        restart()
    }

    func unpair() {
        stop()
        PairingStore.clear()
        pairing = nil
        state = nil
        lastSuccess = nil
    }

    func setActive(_ active: Bool) {
        active ? start() : stop()
    }

    private func start() {
        guard loop == nil, pairing != nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func stop() {
        loop?.cancel()
        loop = nil
    }

    private func restart() {
        stop()
        start()
    }

    private var generation = 0

    func refresh() async {
        guard let request = request("GET", "/v1/state") else { return }
        generation += 1
        let mine = generation
        do {
            let (data, response) = try await session.data(for: request)
            // A newer refresh started meanwhile: its answer wins.
            guard mine == generation else { return }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401 {
                problem = L("The Mac does not know this key anymore. Pair again.",
                            "O Mac não reconhece mais esta chave. Pareie de novo.")
                return
            }
            guard status == 200 else {
                problem = "HTTP \(status)"
                return
            }
            state = try JSONDecoder().decode(MacState.self, from: data)
            lastSuccess = Date()
            problem = nil
        } catch is DecodingError {
            problem = L("The Mac answered in a format this app does not know. Update both.",
                        "O Mac respondeu num formato que este app não conhece. Atualize os dois.")
        } catch {
            guard mine == generation else { return }
            problem = L("Can't reach the Mac. Same Wi-Fi? EasyAgents open with the iPhone allowed?",
                        "Não achei o Mac. Mesma rede Wi-Fi? EasyAgents aberto com o iPhone permitido?")
            findMacAgain()
        }
    }

    // MARK: - Finding the Mac when its address changes

    private var finder: MacFinder?

    /// The Mac's address changes when it joins another network or DHCP hands out a new one.
    /// Look for it again over Bonjour by its name, and keep the pairing key.
    private func findMacAgain() {
        guard finder == nil, let pairing = pairing else { return }
        let finder = MacFinder(name: pairing.macName) { [weak self] host in
            Task { @MainActor in
                guard let self = self else { return }
                self.finder = nil
                guard let host = host, var updated = self.pairing, host != updated.host else { return }
                updated.host = host
                PairingStore.save(updated)
                self.pairing = updated
                await self.refresh()
            }
        }
        self.finder = finder
        finder.start()
    }

    /// Sends text to a session through the Mac. Returns what the Mac said.
    func send(_ text: String, to sessionId: String) async -> (ok: Bool, message: String) {
        let result = await post("/v1/send", ["session": sessionId, "text": text])
        await refresh()
        return result
    }

    func decide(_ sessionId: String, allow: Bool) async -> (ok: Bool, message: String) {
        let result = await post("/v1/decide", ["session": sessionId, "allow": allow])
        try? await Task.sleep(nanoseconds: 700_000_000)
        await refresh()
        return result
    }

    private func post(_ path: String, _ body: [String: Any]) async -> (ok: Bool, message: String) {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data()
        guard var request = request("POST", path, body: data) else { return (false, L("Not paired", "Não pareado")) }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // Sending can take a while on the Mac (resuming a closed session): don't give up and resend.
        request.timeoutInterval = 45
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            let message = (object?["message"] as? String) ?? (object?["error"] as? String) ?? ""
            return (status == 200, status == 200 ? (message.isEmpty ? L("Done ✓", "Feito ✓") : message) : message)
        } catch {
            return (false, L("Can't reach the Mac.", "Não achei o Mac."))
        }
    }

    /// Signed with the pairing key (see RequestSignature): the key itself never leaves the phone.
    private func request(_ method: String, _ path: String, body: Data = Data()) -> URLRequest? {
        guard let pairing = pairing, let url = pairing.baseURL?.appendingPathComponent(path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body.isEmpty ? nil : body
        for (name, value) in RequestSignature.headers(key: pairing.key, method: method, path: path, body: body) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        request.setValue(UIDevice.current.name, forHTTPHeaderField: "X-Device-Name")
        return request
    }
}

/// English or Brazilian Portuguese, by the phone's language.
func L(_ en: String, _ pt: String) -> String {
    (Locale.preferredLanguages.first ?? "en").hasPrefix("pt") ? pt : en
}

/// Finds the paired Mac's current local address over Bonjour (`_easyagents._tcp`), by name.
final class MacFinder {
    private let name: String
    private let done: (String?) -> Void
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var finished = false

    init(name: String, done: @escaping (String?) -> Void) {
        self.name = name
        self.done = done
    }

    func start() {
        let browser = NWBrowser(for: .bonjour(type: "_easyagents._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self = self else { return }
            let match = results.first { result in
                if case .service(let name, _, _, _) = result.endpoint { return name == self.name }
                return false
            }
            if let match = match { self.resolve(match.endpoint) }
        }
        browser.start(queue: .main)
        self.browser = browser
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.finish(nil) }
    }

    /// Connecting to the service is how Network.framework tells its address.
    private func resolve(_ endpoint: NWEndpoint) {
        guard connection == nil else { return }
        let parameters = NWParameters.tcp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let self = self, case .ready = state,
                  case .hostPort(let host, _)? = connection?.currentPath?.remoteEndpoint,
                  case .ipv4(let address) = host else { return }
            let text = address.rawValue.map(String.init).joined(separator: ".")
            self.finish(LocalNetwork.isPrivate(host: text) ? text : nil)
        }
        connection.start(queue: .main)
        self.connection = connection
    }

    private func finish(_ host: String?) {
        guard !finished else { return }
        finished = true
        browser?.cancel()
        connection?.cancel()
        done(host)
    }
}
