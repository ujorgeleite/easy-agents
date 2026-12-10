import CryptoKit
import Foundation

// The few bits of HTTP/1.1 the iPhone bridge needs: one small request per connection, JSON out,
// every request signed with the pairing key. Shared with the iPhone app (linked into ios/).

/// A request from the iPhone app.
public struct HTTPRequest {
    public let method: String
    public let path: String
    /// Header names in lower case.
    public let headers: [String: String]
    public let body: Data

    public static let maxHeaderBytes = 16 * 1024
    public static let maxBodyBytes = 64 * 1024

    public enum Parse {
        /// Keep reading.
        case incomplete
        /// Malformed or too large: answer 400 and close.
        case invalid
        case request(HTTPRequest)
    }

    public var jsonBody: [String: Any]? { try? JSONSerialization.jsonObject(with: body) as? [String: Any] }

    /// Parses the bytes received so far, within the size limits.
    public static func parse(_ data: Data) -> Parse {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > maxHeaderBytes ? .invalid : .incomplete
        }
        guard end.lowerBound <= maxHeaderBytes else { return .invalid }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count >= 2 else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length: Int
        if let declared = headers["content-length"] {
            guard let value = Int(declared), value >= 0, value <= maxBodyBytes else { return .invalid }
            length = value
        } else {
            length = 0
        }
        let body = data[end.upperBound...]
        guard body.count >= length else { return .incomplete }
        return .request(HTTPRequest(method: String(first[0]),
                                    path: String(first[1].split(separator: "?").first ?? ""),
                                    headers: headers,
                                    body: Data(body.prefix(length))))
    }
}

/// A JSON response, ready to send.
public struct HTTPResponse {
    public let data: Data

    public static func json(_ object: Any, status: Int = 200) -> HTTPResponse {
        let body = JSONSerialization.isValidJSONObject(object)
            ? ((try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8))
            : Data("{}".utf8)
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                      404: "Not Found", 409: "Conflict", 502: "Bad Gateway"][status] ?? "OK"
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: application/json; charset=utf-8\r\n"
        head += "Content-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return HTTPResponse(data: Data(head.utf8) + body)
    }
}

/// Requests are signed with the pairing key instead of carrying it, so the key never travels
/// after pairing, and a request seen on the network cannot be sent again.
///
/// Signature = base64(HMAC-SHA256(key, "METHOD\nPATH\nTIME\nNONCE\nsha256hex(BODY)")), in the
/// headers `X-EA-Time` (Unix seconds), `X-EA-Nonce` and `X-EA-Signature`.
public enum RequestSignature {
    /// How far the phone's clock may be from the Mac's.
    public static let allowedSkew: TimeInterval = 90

    public static func sign(key: String, method: String, path: String, time: Int, nonce: String, body: Data) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: message(method, path, time, nonce, body),
                                                  using: SymmetricKey(data: Data(key.utf8)))
        return Data(mac).base64EncodedString()
    }

    public static func isValid(_ signature: String, key: String, method: String, path: String, time: Int,
                               nonce: String, body: Data) -> Bool {
        guard let code = Data(base64Encoded: signature) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(code, authenticating: message(method, path, time, nonce, body),
                                                      using: SymmetricKey(data: Data(key.utf8)))
    }

    /// The headers for a request, with a fresh nonce.
    public static func headers(key: String, method: String, path: String, body: Data, now: Date = Date()) -> [String: String] {
        let time = Int(now.timeIntervalSince1970)
        let nonce = UUID().uuidString
        return ["X-EA-Time": String(time), "X-EA-Nonce": nonce,
                "X-EA-Signature": sign(key: key, method: method, path: path, time: time, nonce: nonce, body: body)]
    }

    private static func message(_ method: String, _ path: String, _ time: Int, _ nonce: String, _ body: Data) -> Data {
        let digest = SHA256.hash(data: body).map { String(format: "%02x", $0) }.joined()
        return Data("\(method)\n\(path)\n\(time)\n\(nonce)\n\(digest)".utf8)
    }
}

/// Addresses that belong to a local network: the only ones the bridge answers.
public enum LocalNetwork {
    /// 10/8, 172.16/12, 192.168/16, 169.254/16 (link-local) and 127/8.
    public static func isPrivate(ipv4 b: [UInt8]) -> Bool {
        guard b.count == 4 else { return false }
        return b[0] == 10 || b[0] == 127 || (b[0] == 172 && (16...31).contains(b[1]))
            || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
    }

    /// ::1, fe80::/10 (link-local), fc00::/7 (unique local), and IPv4-mapped private addresses.
    public static func isPrivate(ipv6 b: [UInt8]) -> Bool {
        guard b.count == 16 else { return false }
        if b[0..<15].allSatisfy({ $0 == 0 }) && b[15] == 1 { return true }
        if b[0] == 0xfe && (b[1] & 0xc0) == 0x80 { return true }
        if (b[0] & 0xfe) == 0xfc { return true }
        if b[0..<10].allSatisfy({ $0 == 0 }) && b[10] == 0xff && b[11] == 0xff { return isPrivate(ipv4: Array(b[12..<16])) }
        return false
    }

    /// A dotted IPv4 string in a private range (what a pairing link may point at).
    public static func isPrivate(host: String) -> Bool {
        let parts = host.split(separator: ".").compactMap { UInt8($0) }
        return parts.count == 4 && host.split(separator: ".").count == 4 && isPrivate(ipv4: parts)
    }
}
