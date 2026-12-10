import XCTest
@testable import QueueCore

final class UsageAPITests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_796_906_980) // 2026-12-10 13:49 CET

    func testParsesTheUsageAnswer() throws {
        let json = """
        {"five_hour": {"utilization": 53.0, "resets_at": "2026-12-10T12:59:59.943648+00:00"},
         "seven_day": {"utilization": 55, "resets_at": "2026-12-12T23:59:59+00:00"},
         "seven_day_opus": null}
        """
        let snapshot = try XCTUnwrap(UsageAPI.parse(Data(json.utf8), now: now))
        XCTAssertEqual(snapshot.fiveHour?.usedPercentage, 53)
        XCTAssertEqual(snapshot.fiveHour?.resetsAt, 1_796_907_599)
        XCTAssertEqual(snapshot.sevenDay?.usedPercentage, 55)
        XCTAssertEqual(snapshot.sevenDay?.resetsAt, 1_797_119_999)
        XCTAssertEqual(snapshot.updatedAt, now.timeIntervalSince1970)
    }

    func testWindowWithoutUsageIsDropped() throws {
        let json = #"{"five_hour": null, "seven_day": {"utilization": 12, "resets_at": null}}"#
        let snapshot = try XCTUnwrap(UsageAPI.parse(Data(json.utf8), now: now))
        XCTAssertNil(snapshot.fiveHour)
        XCTAssertEqual(snapshot.sevenDay, UsageWindow(usedPercentage: 12, resetsAt: nil))
    }

    func testAnErrorIsNotUsage() {
        let json = #"{"type":"error","error":{"type":"authentication_error"}}"#
        XCTAssertNil(UsageAPI.parse(Data(json.utf8), now: now))
    }

    func testTokenExpiry() {
        func credentials(expiresAt: Double) -> Data {
            Data(#"{"claudeAiOauth": {"accessToken": "tok", "expiresAt": \#(Int(expiresAt))}}"#.utf8)
        }
        let later = (now.timeIntervalSince1970 + 3600) * 1000
        let earlier = (now.timeIntervalSince1970 - 60) * 1000
        XCTAssertEqual(UsageAPI.token(fromCredentials: credentials(expiresAt: later), now: now), .success("tok"))
        XCTAssertEqual(UsageAPI.token(fromCredentials: credentials(expiresAt: earlier), now: now), .failure(.expiredToken))
        XCTAssertEqual(UsageAPI.token(fromCredentials: Data(#"{"mcpOAuth": {}}"#.utf8), now: now), .failure(.noToken))
    }
}

final class LocalHTTPTests: XCTestCase {
    private func request(_ text: String) -> HTTPRequest? {
        if case .request(let request) = HTTPRequest.parse(Data(text.utf8)) { return request }
        return nil
    }

    private func isInvalid(_ text: String) -> Bool {
        if case .invalid = HTTPRequest.parse(Data(text.utf8)) { return true }
        return false
    }

    func testWaitsForTheWholeRequest() {
        let head = "POST /v1/send HTTP/1.1\r\nHost: mac\r\nContent-Length: 11\r\nX-EA-Nonce: n\r\n\r\n"
        XCTAssertNil(request("POST /v1/send HTTP/1.1\r\nHost: mac"), "headers not finished")
        XCTAssertNil(request(head + "{\"a\":"), "body not finished")
        let parsed = request(head + "{\"a\":\"bcd\"}")
        XCTAssertEqual(parsed?.method, "POST")
        XCTAssertEqual(parsed?.path, "/v1/send")
        XCTAssertEqual(parsed?.headers["x-ea-nonce"], "n")
        XCTAssertEqual(parsed?.jsonBody?["a"] as? String, "bcd")
    }

    func testDropsTheQueryAndHandlesNoBody() {
        let parsed = request("GET /v1/state?x=1 HTTP/1.1\r\nHost: mac\r\n\r\n")
        XCTAssertEqual(parsed?.path, "/v1/state")
        XCTAssertEqual(parsed?.body.count, 0)
    }

    func testRejectsBadOrHugeLengths() {
        XCTAssertTrue(isInvalid("POST / HTTP/1.1\r\nContent-Length: -1\r\n\r\n"))
        XCTAssertTrue(isInvalid("POST / HTTP/1.1\r\nContent-Length: abc\r\n\r\n"))
        XCTAssertTrue(isInvalid("POST / HTTP/1.1\r\nContent-Length: 999999\r\n\r\n"))
        XCTAssertTrue(isInvalid("GET / HTTP/1.1\r\nX: " + String(repeating: "a", count: 20_000)))
    }

    func testJSONResponse() {
        let text = String(decoding: HTTPResponse.json(["ok": true], status: 401).data, as: UTF8.self)
        XCTAssertTrue(text.hasPrefix("HTTP/1.1 401 Unauthorized\r\n"))
        XCTAssertTrue(text.contains("Content-Length: 11\r\n"))
        XCTAssertTrue(text.hasSuffix("{\"ok\":true}"))
        // Not JSON (a Date): an empty object instead of a crash.
        XCTAssertTrue(String(decoding: HTTPResponse.json(["d": Date()]).data, as: UTF8.self).hasSuffix("{}"))
    }

    func testSignatureCoversEveryPart() {
        let body = Data("{\"text\":\"hi\"}".utf8)
        let signature = RequestSignature.sign(key: "k", method: "POST", path: "/v1/send", time: 100, nonce: "n", body: body)
        XCTAssertTrue(RequestSignature.isValid(signature, key: "k", method: "POST", path: "/v1/send", time: 100, nonce: "n", body: body))
        XCTAssertFalse(RequestSignature.isValid(signature, key: "other", method: "POST", path: "/v1/send", time: 100, nonce: "n", body: body))
        XCTAssertFalse(RequestSignature.isValid(signature, key: "k", method: "POST", path: "/v1/decide", time: 100, nonce: "n", body: body))
        XCTAssertFalse(RequestSignature.isValid(signature, key: "k", method: "POST", path: "/v1/send", time: 101, nonce: "n", body: body))
        XCTAssertFalse(RequestSignature.isValid(signature, key: "k", method: "POST", path: "/v1/send", time: 100, nonce: "m", body: body))
        XCTAssertFalse(RequestSignature.isValid(signature, key: "k", method: "POST", path: "/v1/send", time: 100, nonce: "n", body: Data("x".utf8)))
    }

    func testPrivateAddresses() {
        XCTAssertTrue(LocalNetwork.isPrivate(host: "192.168.1.20"))
        XCTAssertTrue(LocalNetwork.isPrivate(host: "10.0.0.2"))
        XCTAssertTrue(LocalNetwork.isPrivate(host: "172.20.1.1"))
        XCTAssertFalse(LocalNetwork.isPrivate(host: "172.32.1.1"))
        XCTAssertFalse(LocalNetwork.isPrivate(host: "8.8.8.8"))
        XCTAssertFalse(LocalNetwork.isPrivate(host: "evil.example.com"))
        XCTAssertTrue(LocalNetwork.isPrivate(ipv6: [0xfe, 0x80] + Array(repeating: 0, count: 13) + [1]))
        XCTAssertTrue(LocalNetwork.isPrivate(ipv6: Array(repeating: 0, count: 10) + [0xff, 0xff, 192, 168, 0, 5]))
        XCTAssertFalse(LocalNetwork.isPrivate(ipv6: [0x20, 0x01] + Array(repeating: 0, count: 14)))
    }
}
