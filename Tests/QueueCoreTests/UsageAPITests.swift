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
