import XCTest
import UIKit

final class FeedUITests: XCTestCase {
    private enum VideoFixture { case original, quotedWithPhoto, detailOnlyPoster, brokenPoster }
    @MainActor private func fixtureApp(probe: Bool = false, video: VideoFixture? = nil, rich: Bool = false, livePhoto: Bool = false, galleryCount: Int = 1, distinctRefresh: Bool = false, failFirstCommentsRequest: Bool = false, emptyCommentsFetchFailure: Bool = false, storage: UUID? = nil, appearance: String = "system") -> XCUIApplication {
        let picture = ["url": "https://fixture.invalid/photo.png"]
        let user = ["id": "2", "screen_name": "测试作者"]
        let now = Int(Date.now.timeIntervalSince1970)
        let cards: [[String: Any]] = (0..<48).map { index in
            var post: [String: Any] = ["id": String(1000 + index), "user": user, "text": "滚动测试 \(index)" + String(repeating: "<br>图文测试。", count: index % 4), "comments_count": 1, "reposts_count": 1]
            post["created_at"] = now - 22500 - index * 3600
            if rich && index == 0 { post["text"] = "<a href='/u/2'>@测试作者</a><br>#城市散步# <img alt='[笑]' src='https://fixture.invalid/photo.png'><br>进入正文" }
            if index.isMultiple(of: 2) { post["pics"] = Array(repeating: picture, count: [1, 4, 9][(index / 2) % 3]) }
            if index == 0 && galleryCount > 1 { post["pics"] = Array(repeating: picture, count: galleryCount) }
            if livePhoto && index == 0 { post["pics"] = [["url": "https://fixture.invalid/photo.png", "type": "livephoto", "videoSrc": "https://fixture.invalid/clip.mov"]] }
            if index % 3 == 1 { post["retweeted_status"] = ["user": user, "text": "引用内容"] }
            if let video, index == 0 {
                let page: [String: Any] = ["page_title": "城市散步", "page_pic": ["url": "https://fixture.invalid/poster.png"], "media_info": ["stream_url_hd": "https://fixture.invalid/clip.mp4"]]
                switch video {
                case .original, .detailOnlyPoster:
                    post.removeValue(forKey: "pics"); post["page_info"] = video == .detailOnlyPoster ? page.filter { $0.key != "page_pic" } : page
                case .brokenPoster:
                    post.removeValue(forKey: "pics"); post["page_info"] = page.merging(["page_pic": "https://fixture.invalid/broken.png"]) { _, new in new }
                case .quotedWithPhoto: post["retweeted_status"] = ["user": user, "text": "原文视频", "page_info": page] as [String: Any]
                }
            }
            return ["mblog": post]
        }
        let root: [String: Any] = ["id": "1", "user": user, "text": "评论正文", "total_number": 1, "created_at": now - 11700]
        let child: [String: Any] = ["id": "11", "user": user, "text": "回复正文", "created_at": now - 8100]
        let profile = ["id": "2", "screen_name": "测试作者", "description": "沿途的风景", "follow_count": "28", "followers_count": "36", "cover_image_phone": "https://fixture.invalid/photo.png"]
        var detail = cards[0]["mblog"] as! [String: Any]
        detail["edit_count"] = 1
        if video == .detailOnlyPoster || video == .brokenPoster {
            var page = detail["page_info"] as! [String: Any]; page["page_pic"] = "https://fixture.invalid/poster.png"; detail["page_info"] = page
        }
        let routes: [String: Any] = ["/api/container/getIndex": ["ok": 1, "data": ["cards": cards, "userInfo": profile]], "/statuses/show": ["ok": 1, "data": detail], "/comments/hotflow": ["ok": 1, "data": ["data": [root]]], "/api/comments/show": ["ok": 1, "data": ["data": [["id": "3", "user": user, "text": "最新评论"]]]], "/comments/hotFlowChild": ["ok": 1, "data": [child]], "/api/statuses/repostTimeline": ["ok": 1, "data": ["data": [cards[1]["mblog"]!], "max": 1]]]
        var responses = routes.mapValues { try! JSONSerialization.data(withJSONObject: $0) }
        if distinctRefresh { responses["/api/container/getIndex#refresh"] = Data(#"{"ok":1,"data":{"cards":[{"mblog":{"id":900,"text":"刷新后的微博"}}]}}"#.utf8) }
        if failFirstCommentsRequest {
            responses["/comments/hotflow#refresh"] = responses["/comments/hotflow"]
            responses["/comments/hotflow"] = Data(#"{"ok":0,"msg":"评论加载失败，请稍后重试。"}"#.utf8)
        }
        if emptyCommentsFetchFailure {
            responses["/comments/hotflow"] = Data(#"{"ok":0,"msg":"数据获取失败"}"#.utf8)
            responses["/api/comments/show"] = Data(#"{"ok":0,"msg":"数据获取失败"}"#.utf8)
        }
        responses["/ajax/statuses/editHistory"] = Data(#"{"ok":1,"max_page":1,"statuses":[{"text":"修订后的正文"},{"history_type":1,"text":"修改了可见范围"}]}"#.utf8)
        responses["/photo.png"] = UIImage(systemName: "photo.fill")!.pngData()!
        if livePhoto { responses["/clip.mov"] = Data("unavailable".utf8) }
        if video != nil {
            responses["/broken.png"] = Data("image unavailable".utf8)
            let size = CGSize(width: 160, height: 90)
            responses["/poster.png"] = UIGraphicsImageRenderer(size: size).pngData { context in
                UIColor(red: 0.12, green: 0.76, blue: 0.65, alpha: 1).setFill(); context.fill(CGRect(origin: .zero, size: size))
            }
        }
        let app = XCUIApplication(); app.launchEnvironment["COBO_UI_RESPONSES"] = String(decoding: try! JSONEncoder().encode(responses), as: UTF8.self)
        if let storage { app.launchEnvironment["COBO_UI_STORAGE"] = storage.uuidString }
        app.launchArguments = ["-appearance", appearance] + (probe ? ["-measure-scroll"] : []); app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["open-post-1000"].firstMatch.waitForExistence(timeout: 8))
        return app
    }

    @MainActor func testUnavailableLiveClipOffersRetryAndKeepsGallery() {
        let app = fixtureApp(livePhoto: true); app.buttons["查看第 1 张图片"].firstMatch.tap()
        app.buttons["播放实况"].tap()
        XCTAssertTrue(app.buttons["重试"].waitForExistence(timeout: 6)); app.navigationBars["实况图"].buttons.firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["gallery-count"].firstMatch.waitForExistence(timeout: 4))
    }

    @MainActor func testRichCardSeparatesMentionTopicAndBodyTaps() {
        let app = fixtureApp(rich: true), body = app.descendants(matching: .any)["open-post-1000"].firstMatch
        func tapLine(_ position: CGFloat) { body.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: position)).tap() }
        tapLine(0.16); XCTAssertTrue(app.staticTexts["UID · 2"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tapLine(0.50); XCTAssertTrue(app.navigationBars["#城市散步#"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        tapLine(0.84); XCTAssertTrue(app.navigationBars["微博正文"].waitForExistence(timeout: 5))
    }

    @MainActor func testEditedDetailOpensHistory() {
        let app = fixtureApp(); app.buttons["open-post-1000"].tap()
        let history = app.buttons["edit-history"]
        XCTAssertTrue(history.waitForExistence(timeout: 5)); history.tap()
        XCTAssertTrue(app.navigationBars["编辑历史"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["修订后的正文"].exists); XCTAssertTrue(app.staticTexts["修改了可见范围"].exists)
    }

    @MainActor func testPublicLoginMethodSwitchWithoutSendingSMS() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["COBO_LIVE_LOGIN_PAGE"] == "1", "仅在显式检查微博公开登录页时联网")
        let app = fixtureApp()
        app.tabBars.buttons["我"].tap()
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
        XCTAssertTrue(actions.allSatisfy(\.isHittable)); XCTAssertFalse(app.tabBars.buttons["我"].isHittable)
        for (left, right) in zip(actions, actions.dropFirst()) {
            XCTAssertLessThan(left.frame.midX, right.frame.midX); XCTAssertEqual(left.frame.midY, right.frame.midY, accuracy: 2)
        }
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.buttons["取消本地收藏"].exists)
        app.buttons["查看第 1 张图片"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["gallery-count"].firstMatch.waitForExistence(timeout: 3))
        app.buttons["关闭"].tap()
        app.navigationBars["微博正文"].buttons.firstMatch.tap()
        app.tabBars.buttons["我"].tap()
        app.buttons["account-saved"].tap()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 3))
    }

    @MainActor func testReopeningPostReloadsCommentsWithoutRetryButton() {
        let app = fixtureApp(failFirstCommentsRequest: true), post = app.buttons["open-post-1000"]
        post.tap()
        XCTAssertTrue(app.staticTexts["载入失败"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["评论加载失败，请稍后重试。"].exists)
        XCTAssertFalse(app.buttons["重试"].exists)
        app.navigationBars["微博正文"].buttons.firstMatch.tap()
        post.tap()
        XCTAssertTrue(app.staticTexts["评论正文"].waitForExistence(timeout: 5))
    }

    @MainActor func testEmptyCommentsShowEmptyStateInsteadOfFailureOrRetry() {
        let app = fixtureApp(emptyCommentsFetchFailure: true)
        app.buttons["open-post-1000"].tap()
        XCTAssertTrue(app.staticTexts["还没有评论"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["载入失败"].exists)
        XCTAssertFalse(app.buttons["重试"].exists)
    }

    @MainActor func testHomeTabRemainsSelectedWhenScrolling() {
        let app = fixtureApp(distinctRefresh: true)
        let feed = app.tabBars.buttons["微博"], timeline = app.collectionViews["post-list"]
        XCTAssertTrue(feed.isSelected)
        timeline.swipeUp(velocity: .fast)
        XCTAssertFalse(app.buttons["open-post-1000"].isHittable)
        let scrolled = XCTAttachment(screenshot: app.screenshot()); scrolled.name = "滚动时的系统标签栏"; scrolled.lifetime = .keepAlways; add(scrolled)
        timeline.swipeDown(velocity: .slow)
        XCTAssertTrue(feed.isSelected)
        XCTAssertTrue(app.buttons["推荐"].isSelected)
        XCTAssertFalse(app.buttons["open-post-900"].exists)
    }

    @MainActor func testNativeChannelSelectionInLightAndDarkAppearance() {
        for appearance in ["light", "dark"] {
            let app = fixtureApp(appearance: appearance)
            let navigation = app.navigationBars["微博"]
            let recommended = navigation.buttons["推荐"], following = navigation.buttons["关注"]
            XCTAssertTrue(recommended.isSelected)
            following.tap()
            XCTAssertTrue(following.isSelected)
            XCTAssertTrue(app.staticTexts["需要微博账号"].waitForExistence(timeout: 5))
            let screenshot = XCTAttachment(screenshot: navigation.screenshot())
            screenshot.name = "Timeline picker – \(appearance)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            recommended.tap()
            XCTAssertTrue(recommended.isSelected)
            app.terminate()
        }
    }

    @MainActor func testFeedScrollToTopButtonReturnsToFirstPost() {
        let app = fixtureApp(), firstPost = app.buttons["open-post-1000"]
        let timeline = app.collectionViews["post-list"], feedTab = app.tabBars.buttons["微博"]
        let scrollToTop = app.buttons["scroll-to-top"]
        let collapsible = if #available(iOS 26, *) { UIDevice.current.userInterfaceIdiom == .phone } else { false }
        let expandedWidth = feedTab.frame.width
        XCTAssertFalse(scrollToTop.exists)
        timeline.swipeUp(velocity: .fast)
        let firstPostHidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: firstPost)
        XCTAssertEqual(XCTWaiter.wait(for: [firstPostHidden], timeout: 5), .completed)
        if collapsible {
            func assertCollapsedAndAligned(line: UInt = #line) {
                let aligned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let tab = feedTab.frame
                    guard tab.width > 0, tab.width < expandedWidth - 8, scrollToTop.exists else { return false }
                    let button = scrollToTop.frame
                    return button.minX > tab.maxX && abs(button.midY - tab.midY) <= 2
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [aligned], timeout: 10), .completed,
                               "Feed tab: \(feedTab.frame), back to top: \(scrollToTop.frame)", line: line)
            }
            assertCollapsedAndAligned()
            timeline.swipeUp(velocity: .fast)
            timeline.swipeDown(velocity: .slow)
            let expanded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                abs(feedTab.frame.width - expandedWidth) < 4
            }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [expanded], timeout: 10), .completed)
            XCTAssertFalse(firstPost.isHittable)
            XCTAssertTrue(scrollToTop.waitForNonExistence(timeout: 5))
            timeline.swipeUp(velocity: .fast)
            assertCollapsedAndAligned()
        }
        XCTAssertTrue(scrollToTop.waitForExistence(timeout: 5))
        let buttonFrame = scrollToTop.frame
        XCTAssertEqual(buttonFrame.width, 46, accuracy: 4)
        XCTAssertEqual(buttonFrame.height, 46, accuracy: 4)
        XCTAssertTrue(scrollToTop.isHittable)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Back to top with collapsed dock"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        scrollToTop.tap()
        let firstPostVisible = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: firstPost)
        XCTAssertEqual(XCTWaiter.wait(for: [firstPostVisible], timeout: 5), .completed)
        XCTAssertTrue(scrollToTop.waitForNonExistence(timeout: 5))
    }

    @MainActor func testReturningFromPostDetailHidesScrollToTopWhenDockExpands() throws {
        let app = fixtureApp(), firstPost = app.buttons["open-post-1000"]
        let timeline = app.collectionViews["post-list"], feedTab = app.tabBars.buttons["微博"]
        let scrollToTop = app.buttons["scroll-to-top"]
        let collapsible = if #available(iOS 26, *) { UIDevice.current.userInterfaceIdiom == .phone } else { false }
        guard collapsible else { return }
        let expandedWidth = feedTab.frame.width
        timeline.swipeUp(velocity: .fast)
        let firstPostHidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: firstPost)
        XCTAssertEqual(XCTWaiter.wait(for: [firstPostHidden], timeout: 5), .completed)
        let collapsed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let tab = feedTab.frame
            return tab.width > 0 && tab.width < expandedWidth - 8 && scrollToTop.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [collapsed], timeout: 10), .completed,
                       "Feed tab: \(feedTab.frame), back to top: \(scrollToTop.frame)")

        let visiblePost = try XCTUnwrap(
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'open-post-'"))
                .allElementsBoundByIndex.first(where: \.isHittable)
        )
        visiblePost.tap()
        let detailBar = app.navigationBars["微博正文"]
        XCTAssertTrue(detailBar.waitForExistence(timeout: 5))
        detailBar.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["微博"].waitForExistence(timeout: 5))

        let expandedAfterReturn = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let tab = feedTab.frame
            return abs(tab.width - expandedWidth) < 4 && !scrollToTop.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [expandedAfterReturn], timeout: 5), .completed,
                       "Feed tab: \(feedTab.frame), expandedWidth: \(expandedWidth), scrollToTop exists: \(scrollToTop.exists), frame: \(scrollToTop.frame)")

        timeline.swipeUp(velocity: .fast)
        let recollapsed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let tab = feedTab.frame
            guard tab.width > 0, tab.width < expandedWidth - 8, scrollToTop.exists else { return false }
            let button = scrollToTop.frame
            return button.minX > tab.maxX && abs(button.midY - tab.midY) <= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [recollapsed], timeout: 10), .completed,
                       "Feed tab: \(feedTab.frame), back to top: \(scrollToTop.frame)")
    }

    @MainActor func testPullToRefreshReloadsFeed() {
        let app = fixtureApp(distinctRefresh: true)
        let timeline = app.collectionViews["post-list"]
        let start = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15))
        let end = timeline.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.5)
        XCTAssertTrue(app.buttons["open-post-900"].waitForExistence(timeout: 12))
    }

    @MainActor func testReturningFromBackgroundDoesNotRefreshHomeFeed() {
        let app = fixtureApp(distinctRefresh: true)
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["open-post-900"].waitForExistence(timeout: 2))
    }

    @MainActor func testReturningFromBackgroundOnAnotherTabDoesNotRefreshHomeFeed() {
        let app = fixtureApp(distinctRefresh: true)
        app.tabBars.buttons["我"].tap()
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.tabBars.buttons["我"].isSelected)
        app.tabBars.buttons["微博"].tap()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["open-post-900"].waitForExistence(timeout: 2))
    }

    @MainActor func testColdLaunchCanResumeScrollingFromSavedPost() {
        let app = fixtureApp(storage: UUID()), firstPost = app.buttons["open-post-1000"]
        app.collectionViews["post-list"].swipeUp(velocity: .fast)
        XCTAssertFalse(firstPost.isHittable)
        app.terminate()
        app.launch()
        let resume = app.buttons["resume-timeline"]
        XCTAssertTrue(resume.waitForExistence(timeout: 5))
        XCTAssertTrue(firstPost.isHittable)
        resume.tap()
        let scrolled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == false"), object: firstPost)
        wait(for: [scrolled], timeout: 5)
    }

    @MainActor func testGalleryPagingZoomAndOneHandedDismissal() {
        let app = fixtureApp(galleryCount: 3), tile = app.buttons["查看第 2 张图片"].firstMatch
        let count = app.descendants(matching: .any)["gallery-count"].firstMatch
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let lower = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.82))
        tile.tap(); XCTAssertTrue(count.waitForExistence(timeout: 4)); XCTAssertEqual(count.label, "2 / 3")
        app.swipeLeft(); XCTAssertEqual(count.label, "3 / 3")
        middle.doubleTap(); middle.press(forDuration: 0.1, thenDragTo: lower); XCTAssertTrue(count.exists)
        middle.doubleTap(); middle.press(forDuration: 0.1, thenDragTo: lower); XCTAssertTrue(count.waitForNonExistence(timeout: 4))
        tile.tap(); XCTAssertTrue(count.waitForExistence(timeout: 4)); middle.tap(); XCTAssertTrue(count.waitForNonExistence(timeout: 4))
    }

    @MainActor func testVideoPosterRendersInFeedAndDetailWithoutPlayback() {
        checkVideoPosters(.original)
    }

    @MainActor func testFeedDisplaysPosterOnlyAvailableFromDetail() {
        checkVideoPosters(.detailOnlyPoster)
    }

    @MainActor func testFeedRecoversFromUnreadablePoster() {
        checkVideoPosters(.brokenPoster)
    }

    @MainActor private func checkVideoPosters(_ fixture: VideoFixture) {
        let app = fixtureApp(video: fixture)
        func checkPreview() {
            let preview = app.buttons["播放视频"].firstMatch
            XCTAssertTrue(preview.waitForExistence(timeout: 5)); XCTAssertEqual(preview.value as? String, "城市散步")
            let posterVisible = NSPredicate { _, _ in
                guard preview.isHittable, preview.frame.width > 100, preview.frame.height > 60, let image = preview.screenshot().image.cgImage,
                      let bitmap = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
                      let pixel = bitmap.data?.assumingMemoryBound(to: UInt8.self) else { return false }
                bitmap.interpolationQuality = .high; bitmap.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                return Int(pixel[1]) - Int(pixel[0]) > 70 && Int(pixel[2]) - Int(pixel[0]) > 50
            }
            let loaded = XCTNSPredicateExpectation(predicate: posterVisible, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 8), .completed, "播放按钮没有渲染样本封面")
        }
        checkPreview(); app.buttons["open-post-1000"].tap()
        XCTAssertTrue(app.navigationBars["微博正文"].waitForExistence(timeout: 5)); checkPreview()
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
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "6小时前")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["open-post-1000"].tap(); app.buttons["detail-more"].tap(); app.buttons["加入稍后再看"].tap()
        XCTAssertTrue(app.staticTexts["3小时前"].waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["reply-1"].isHittable)
        app.buttons["open-thread-1"].tap()
        XCTAssertTrue(app.staticTexts["回复正文"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["2小时前"].waitForExistence(timeout: 5)); XCTAssertTrue(app.buttons["reply-11"].isHittable)
        app.navigationBars["楼中楼"].buttons.firstMatch.tap()
        app.navigationBars["微博正文"].buttons.firstMatch.tap()
        app.tabBars.buttons["我"].tap()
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
