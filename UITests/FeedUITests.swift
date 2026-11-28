import XCTest
import UIKit

final class FeedUITests: XCTestCase {
    @MainActor private func fixtureApp(probe: Bool = false) -> XCUIApplication {
        let picture = ["url": "https://fixture.invalid/photo.png"]
        let user = ["id": "2", "screen_name": "测试作者"]
        let cards: [[String: Any]] = (0..<48).map { index in
            var post: [String: Any] = ["id": String(1000 + index), "user": user, "text": "滚动测试 \(index)" + String(repeating: "<br>图文测试。", count: index % 4), "comments_count": 1, "reposts_count": 1]
            if index.isMultiple(of: 2) { post["pics"] = Array(repeating: picture, count: [1, 4, 9][(index / 2) % 3]) }
            if index % 3 == 1 { post["retweeted_status"] = ["user": user, "text": "引用内容"] }
            return ["mblog": post]
        }
        let root: [String: Any] = ["id": "1", "user": user, "text": "评论正文", "total_number": 1]
        let routes: [String: Any] = ["/api/container/getIndex": ["ok": 1, "data": ["cards": cards]], "/statuses/show": ["ok": 1, "data": cards[0]["mblog"]!], "/comments/hotflow": ["ok": 1, "data": ["data": [root]]], "/comments/hotFlowChild": ["ok": 1, "data": [["id": "11", "user": user, "text": "回复正文"]]], "/api/statuses/repostTimeline": ["ok": 1, "data": ["data": [cards[1]["mblog"]!], "max": 1]]]
        var responses = routes.mapValues { try! JSONSerialization.data(withJSONObject: $0) }
        responses["/photo.png"] = UIImage(systemName: "photo.fill")!.pngData()!
        let app = XCUIApplication(); app.launchEnvironment["COBO_UI_RESPONSES"] = String(decoding: try! JSONEncoder().encode(responses), as: UTF8.self)
        app.launchArguments = probe ? ["-measure-scroll"] : []; app.launch()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor func testPublicLoginMethodSwitchWithoutSendingSMS() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["COBO_LIVE_LOGIN_PAGE"] == "1", "仅在显式检查微博公开登录页时联网")
        let app = fixtureApp()
        app.buttons["dock-profile"].tap()
        app.buttons["登录微博"].tap()
        let page = app.webViews.firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 10))
        func method(_ labels: [String]) -> XCUIElement {
            page.links.matching(NSPredicate(format: "label IN %@", labels)).firstMatch
        }
        let password = method(["账号密码登录", "账号登录"]), sms = method(["短信验证登录", "验证码登录"])
        guard password.waitForExistence(timeout: 45), sms.exists else {
            return XCTFail("官方登录页未显示密码和验证码两种登录方式")
        }
        password.tap()
        XCTAssertTrue(page.secureTextFields.firstMatch.waitForExistence(timeout: 8))
        sms.tap()
        XCTAssertTrue(page.textFields["手机号"].waitForExistence(timeout: 8))
        XCTAssertTrue(page.textFields["验证码"].waitForExistence(timeout: 8))
        XCTAssertFalse(page.secureTextFields.firstMatch.exists)
    }

    @MainActor func testDetailBookmarkAndGallery() {
        let app = fixtureApp()
        app.buttons["open-post-1000"].tap()
        XCTAssertTrue(app.navigationBars["微博正文"].waitForExistence(timeout: 5))
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.buttons["取消本地收藏"].exists)
        app.buttons["查看第 1 张图片"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["1 / 1"].waitForExistence(timeout: 3))
        app.buttons["关闭"].tap()
        app.buttons["dock-profile"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "本地收藏（1）")).firstMatch.tap()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 3))
    }

    @MainActor func testFeedScrollPerformance() throws {
        let app = fixtureApp(probe: true), feed = app.collectionViews["post-list"]
        XCTAssertTrue(feed.exists)
        let options = XCTMeasureOptions(); options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: options) { feed.swipeUp(velocity: .fast) }
        XCTAssertFalse(app.buttons["open-post-1000"].isHittable)
        let sample = app.descendants(matching: .any)["scroll-frame-sample"].firstMatch
        let values = try XCTUnwrap(sample.value as? String).split(separator: "|").compactMap { Double($0) }
        guard values.count == 3 else { return XCTFail("未采集到滚动帧间隔") }
        let report = "intervals=\(Int(values[0])), p95_ms=\(values[1]), late_intervals=\(Int(values[2]))"
        let attachment = XCTAttachment(string: report); attachment.name = "Scroll frame intervals"; attachment.lifetime = .keepAlways; add(attachment)
        XCTAssertGreaterThan(values[0], 30, report)
        XCTAssertLessThan(values[2] / values[0], 0.10, report)
    }

    @MainActor func testThreadAndReadingQueueFromDetail() {
        let app = fixtureApp()
        app.buttons["open-post-1000"].tap(); app.buttons["加入稍后再看"].tap()
        app.buttons["open-thread-1"].tap()
        XCTAssertTrue(app.staticTexts["回复正文"].waitForExistence(timeout: 4))
        app.buttons["dock-profile"].tap()
        XCTAssertFalse(app.buttons["体验离线示例"].exists)
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "稍后再看（1）")).firstMatch.tap()
        app.buttons["reading-1000"].tap()
        XCTAssertTrue(app.navigationBars["微博正文"].waitForExistence(timeout: 4))
        app.buttons["转发列表"].tap()
        XCTAssertTrue(app.buttons["open-post-1001"].waitForExistence(timeout: 4))
    }
}
