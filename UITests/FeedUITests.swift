import XCTest
import UIKit

final class FeedUITests: XCTestCase {
    private enum VideoFixture { case original, quotedWithPhoto }
    @MainActor private func fixtureApp(probe: Bool = false, video: VideoFixture? = nil) -> XCUIApplication {
        let picture = ["url": "https://fixture.invalid/photo.png"]
        let user = ["id": "2", "screen_name": "测试作者"]
        let now = Int(Date.now.timeIntervalSince1970)
        let cards: [[String: Any]] = (0..<48).map { index in
            var post: [String: Any] = ["id": String(1000 + index), "user": user, "text": "滚动测试 \(index)" + String(repeating: "<br>图文测试。", count: index % 4), "comments_count": 1, "reposts_count": 1]
            post["created_at"] = now - 22500 - index * 3600
            if index.isMultiple(of: 2) { post["pics"] = Array(repeating: picture, count: [1, 4, 9][(index / 2) % 3]) }
            if index % 3 == 1 { post["retweeted_status"] = ["user": user, "text": "引用内容"] }
            if let video, index == 0 {
                let page: [String: Any] = ["page_title": "城市散步", "page_pic": ["url": "https://fixture.invalid/poster.png"], "media_info": ["stream_url_hd": "https://fixture.invalid/clip.mp4"]]
                switch video {
                case .original: post.removeValue(forKey: "pics"); post["page_info"] = page
                case .quotedWithPhoto: post["retweeted_status"] = ["user": user, "text": "原文视频", "page_info": page] as [String: Any]
                }
            }
            return ["mblog": post]
        }
        let root: [String: Any] = ["id": "1", "user": user, "text": "评论正文", "total_number": 1, "created_at": now - 11700]
        let child: [String: Any] = ["id": "11", "user": user, "text": "回复正文", "created_at": now - 8100]
        let profile = ["id": "2", "screen_name": "测试作者", "description": "沿途的风景", "follow_count": "28", "followers_count": "36", "cover_image_phone": "https://fixture.invalid/photo.png"]
        let routes: [String: Any] = ["/api/container/getIndex": ["ok": 1, "data": ["cards": cards, "userInfo": profile]], "/statuses/show": ["ok": 1, "data": cards[0]["mblog"]!], "/comments/hotflow": ["ok": 1, "data": ["data": [root]]], "/api/comments/show": ["ok": 1, "data": ["data": [["id": "3", "user": user, "text": "最新评论"]]]], "/comments/hotFlowChild": ["ok": 1, "data": [child]], "/api/statuses/repostTimeline": ["ok": 1, "data": ["data": [cards[1]["mblog"]!], "max": 1]]]
        var responses = routes.mapValues { try! JSONSerialization.data(withJSONObject: $0) }
        responses["/photo.png"] = UIImage(systemName: "photo.fill")!.pngData()!
        if video != nil {
            let size = CGSize(width: 160, height: 90)
            responses["/poster.png"] = UIGraphicsImageRenderer(size: size).pngData { context in
                UIColor(red: 0.12, green: 0.76, blue: 0.65, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
            }
        }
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
        let actions = ["转发微博", "写评论", "本地收藏", "点赞"].map { app.buttons[$0] }
        XCTAssertTrue(actions.allSatisfy(\.isHittable)); XCTAssertFalse(app.buttons["dock-profile"].exists)
        for (left, right) in zip(actions, actions.dropFirst()) {
            XCTAssertLessThan(left.frame.midX, right.frame.midX); XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 2)
        }
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.buttons["取消本地收藏"].exists)
        app.buttons["查看第 1 张图片"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["1 / 1"].waitForExistence(timeout: 3))
        app.buttons["关闭"].tap()
        app.navigationBars["微博正文"].buttons.firstMatch.tap()
        app.buttons["dock-profile"].tap()
        app.buttons["account-saved"].tap()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 3))
    }

    @MainActor func testVideoPosterRendersInFeedAndDetailWithoutPlayback() {
        let app = fixtureApp(video: .original)
        func checkPreview() {
            let preview = app.buttons["播放视频"].firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 5)); XCTAssertEqual(preview.value as? String, "城市散步")
            let posterVisible = NSPredicate { _, _ in
                guard let image = preview.screenshot().image.cgImage,
                      let bitmap = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                      let pixel = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return false }
                bitmap.interpolationQuality = .high; bitmap.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return Int(pixel[1]) - Int(pixel[0]) > 70 && Int(pixel[2]) - Int(pixel[0]) > 50
            }
            let loaded = XCTNSPredicateExpectation(predicate: posterVisible, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed, "播放按钮没有渲染样本封面")
        }
        checkPreview(); app.buttons["open-post-1000"].tap(); checkPreview()
    }

    @MainActor func testQuotedVideoIsNotReplacedByTheRepostingUsersPhoto() {
        let app = fixtureApp(video: .quotedWithPhoto)
        XCTAssertTrue(app.buttons["查看第 1 张图片"].firstMatch.exists)
        let preview = app.buttons["播放视频"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 5)); XCTAssertEqual(preview.value as? String, "城市散步")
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

    @MainActor func testProfileCardShowsReturnedDetailsAndOpensFollowers() {
        let app = fixtureApp()
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "测试作者")).firstMatch.tap()
        XCTAssertTrue(app.staticTexts["沿途的风景"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["UID · 2"].exists)
        let fans = app.buttons["粉丝"]
        XCTAssertEqual(fans.value as? String, "36"); fans.tap()
        XCTAssertTrue(app.navigationBars["粉丝"].waitForExistence(timeout: 5))
    }

    @MainActor func testThreadAndReadingQueueFromDetail() {
        let app = fixtureApp()
        func hasTime(_ text: String) -> Bool { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 5) }
        XCTAssertTrue(hasTime("6小时前"))
        app.buttons["open-post-1000"].tap(); app.buttons["detail-more"].tap(); app.buttons["加入稍后再看"].tap()
        XCTAssertTrue(hasTime("3小时前"))
        app.buttons["open-thread-1"].tap()
        XCTAssertTrue(app.staticTexts["回复正文"].waitForExistence(timeout: 4))
        XCTAssertTrue(hasTime("2小时前"))
        app.buttons["dock-profile"].tap()
        XCTAssertFalse(app.buttons["体验离线示例"].exists)
        app.buttons["account-read-later"].tap()
        app.buttons["reading-1000"].tap()
        XCTAssertTrue(app.navigationBars["微博正文"].waitForExistence(timeout: 4))
        app.buttons["detail-reposts"].tap()
        XCTAssertTrue(app.buttons["open-post-1001"].waitForExistence(timeout: 4))
        app.buttons["detail-comments"].tap(); app.buttons["评论排序"].tap(); app.buttons["最新"].tap()
        XCTAssertTrue(app.staticTexts["最新评论"].waitForExistence(timeout: 5))
    }
}
