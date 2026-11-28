import XCTest
@testable import CoboNative

final class WeiboTimeTests: XCTestCase {
    func testRelativeBoundariesBeforeSwitchingToCalendarDate() throws {
        let time = WeiboTime("Wed Jan 01 00:00:00 +0800 2025"), zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let start = try XCTUnwrap(time.date)
        for (seconds, expected) in [(-1, "刚刚"), (59, "刚刚"), (60, "1分钟前"), (3599, "59分钟前"), (3600, "1小时前"), (86399, "23小时前"), (86400, "01-01")] {
            XCTAssertEqual(time.label(at: start.addingTimeInterval(Double(seconds)), timeZone: zone), expected)
        }
    }

    func testAbsoluteDateUsesTheReadersTimeZoneAndIncludesOtherYears() throws {
        let now = try Date("2025-01-04T00:00:00Z", strategy: .iso8601)
        let time = WeiboTime("2024-12-31T23:10:00Z")
        XCTAssertEqual(time.label(at: now, timeZone: .gmt), "2024-12-31")
        XCTAssertEqual(time.label(at: now, timeZone: try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))), "01-01")
    }

    func testParsingAndCompatibilityWithExistingSnapshots() throws {
        let date = Date(timeIntervalSince1970: 1735689600)
        for raw in ["Wed Jan 01 08:00:00 +0800 2025", "2025-01-01T08:00:00+08:00", "2025-01-01T00:00:00.000Z", "1735689600", "1735689600000"] {
            XCTAssertEqual(WeiboTime(raw).date, date, raw)
            let legacy = try JSONEncoder().encode(raw)
            XCTAssertEqual(try JSONDecoder().decode(WeiboTime.self, from: legacy).date, date)
            XCTAssertEqual(try JSONEncoder().encode(WeiboTime(raw)), legacy)
        }
        XCTAssertNotNil(WeiboTime("2025-01-01 08:00").date); XCTAssertNotNil(WeiboTime("2025-01-01 08:00:10").date)
        XCTAssertEqual(WeiboTime(" 昨天 12:30 ").label(), "昨天 12:30"); XCTAssertEqual(WeiboTime(" ").label(), "")
    }
}
