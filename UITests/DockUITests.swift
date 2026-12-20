import XCTest

final class DockUITests: XCTestCase {
    @MainActor private func launch(order: String = "messages,feed,profile", shortcut: String = "", appearance: String = "light", refreshedPage: Bool = false, readyButton: String = "open-post-720") throws -> XCUIApplication {
        let app = XCUIApplication()
        let now = Int(Date.now.timeIntervalSince1970)
        let stories = [("城市散步", "拐过巷口，旧书店今天开了窗。沿河走了一站，终于找到那棵刚开始变黄的银杏。"), ("岛屿电台", "给周末留一小时空白：把手机收进口袋，只带一本书和一杯咖啡。"), ("窗边手记", "雨停后街道安静了许多。路面反射着灯光，这个时候最适合出门散步。"), ("观鸟日历", "早晨的河岸有了新访客，停下来听，比走得快更容易发现它们。"), ("山野笔记", "从树林走出来时，远处的山脊正好被云勾出一道轮廓。")]
        let cards: [[String: Any]] = stories.enumerated().map { index, story in
            var post: [String: Any] = ["id": String(720 + index), "user": ["id": String(7 + index), "screen_name": story.0], "text": story.1, "source": "周末手记", "comments_count": 6 + index, "attitudes_count": 23 + index, "reposts_count": 2 + index]
            post["created_at"] = now - 2700 - index * 3600
            if index == 1 { post["retweeted_status"] = ["user": ["id": "16", "screen_name": "慢读俱乐部"], "text": "今天读了什么？"] }
            return ["mblog": post]
        }
        let preview = ["id": "83", "user": ["id": "7", "screen_name": "城市散步"], "text": "是的，就在小桥旁边。"] as [String: Any]
        let comments: [[String: Any]] = [
            ["id": "81", "user": ["id": "16", "screen_name": "慢读俱乐部"], "text": "是河边那家吗？下次散步也去看看。", "like_count": 3, "created_at": now - 960, "total_number": 2, "comments": [preview]],
            ["id": "82", "user": ["id": "17", "screen_name": "晴日通信"], "text": "好喜欢这个季节的银杏。", "like_count": 1, "created_at": now - 480],
            ["id": "84", "user": ["id": "7", "screen_name": "城市散步"], "text": "傍晚光线最好，走到桥上还能看见两岸的树。", "created_at": now - 180]
        ]
        let payloads: [String: Any] = ["/api/container/getIndex": ["ok": 1, "data": ["cards": cards]], "/statuses/show": ["ok": 1, "data": cards[0]["mblog"]!], "/comments/hotflow": ["ok": 1, "data": ["data": comments]]]
        var routes = try payloads.mapValues { try JSONSerialization.data(withJSONObject: $0) }
        if refreshedPage { routes["/api/container/getIndex#refresh"] = Data(#"{"ok":1,"data":{"cards":[{"mblog":{"id":900,"text":"刷新后的微博"}}]}}"#.utf8) }
        app.launchEnvironment["COBO_UI_RESPONSES"] = String(decoding: try JSONEncoder().encode(routes), as: UTF8.self)
        app.launchArguments = ["-dock.order", order, "-dock.shortcut", shortcut, "-appearance", appearance]
        app.launch()
        XCTAssertTrue(app.buttons[readyButton].waitForExistence(timeout: 30))
        return app
    }

    @MainActor func testSingleTapOpensFeedWithoutRefreshing() throws {
        let app = try launch(refreshedPage: true), feed = app.tabBars.buttons["微博"]
        app.tabBars.buttons["消息"].tap(); feed.tap()
        XCTAssertTrue(feed.isSelected); XCTAssertTrue(app.buttons["open-post-720"].isHittable)
        XCTAssertFalse(app.buttons["open-post-900"].exists)
    }

    @MainActor func testSwitchingChannelsDoesNotRefreshHomeFeed() throws {
        let app = try launch(refreshedPage: true)
        let recommended = app.buttons["推荐"], following = app.buttons["关注"]
        XCTAssertTrue(app.buttons["open-post-720"].isHittable)
        following.tap()
        XCTAssertTrue(app.buttons["登录微博"].waitForExistence(timeout: 4))
        recommended.tap()
        XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["open-post-900"].exists)
    }

    @MainActor func testDoubleTappingFeedTabRefreshesHomeFeed() throws {
        let app = try launch(refreshedPage: true), feed = app.tabBars.buttons["微博"]
        XCTAssertTrue(app.buttons["open-post-720"].isHittable)
        feed.doubleTap()
        XCTAssertTrue(app.buttons["open-post-900"].waitForExistence(timeout: 10))
    }

    @MainActor func testDoubleTappingActiveChannelRefreshesHomeFeed() throws {
        let app = try launch(refreshedPage: true)
        XCTAssertTrue(app.buttons["open-post-720"].isHittable)
        app.buttons["推荐"].doubleTap()
        XCTAssertTrue(app.buttons["open-post-900"].waitForExistence(timeout: 10))
    }

    @MainActor func testPublishingOpensLoginFromHomeToolbar() throws {
        let app = try launch(readyButton: "home-publish")
        app.buttons["home-publish"].tap()
        let login = app.navigationBars["微博官方登录"]
        XCTAssertTrue(login.waitForExistence(timeout: 5)); login.buttons["取消"].tap()
        XCTAssertTrue(login.waitForNonExistence(timeout: 15))
        XCTAssertTrue(app.tabBars.buttons["微博"].isSelected)
    }

    @MainActor func testAppTextSizeResizesFeedAndPersists() throws {
        let app = try launch()
        func select(_ size: String) {
            app.tabBars.buttons["我"].tap()
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "应用字号")).firstMatch
            if !picker.isHittable { app.swipeUp() }
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
            let option = app.buttons[size]
            XCTAssertTrue(option.waitForExistence(timeout: 8)); option.tap(); app.tabBars.buttons["微博"].tap()
        }
        select("标准"); let normal = app.buttons["open-post-720"].frame.height
        select("特大"); XCTAssertGreaterThan(app.buttons["open-post-720"].frame.height, normal)
        app.terminate(); app.launch(); XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 6))
        XCTAssertGreaterThan(app.buttons["open-post-720"].frame.height, normal); select("跟随系统")
    }

    @MainActor func testDockDestinationsAndIndependentStacks() throws {
        let app = try launch()
        let tabs = app.tabBars.buttons, messages = tabs["消息"], feed = tabs["微博"], profile = tabs["我"]
        XCTAssertLessThan(messages.frame.midX, feed.frame.midX); XCTAssertLessThan(feed.frame.midX, profile.frame.midX)
        XCTAssertFalse(tabs["发现"].exists); XCTAssertFalse(tabs["本地收藏"].exists); XCTAssertFalse(tabs["好友圈"].exists)
        let recommended = app.buttons["推荐"], following = app.buttons["关注"]
        XCTAssertGreaterThanOrEqual(recommended.frame.width, 78); XCTAssertGreaterThanOrEqual(following.frame.width, 78)
        following.tap(); XCTAssertTrue(app.buttons["登录微博"].waitForExistence(timeout: 4))
        recommended.tap(); XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 4))
        app.buttons["搜索与发现"].tap()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.textFields["discover-search"].waitForExistence(timeout: 5))
        messages.tap(); XCTAssertTrue(app.navigationBars["消息"].waitForExistence(timeout: 5))
        feed.tap(); XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
        app.navigationBars["发现"].buttons.firstMatch.tap(); XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 5))
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "COBO 默认底栏"; image.lifetime = .keepAlways; add(image)
        app.buttons["open-post-720"].tap()
        XCTAssertTrue(app.buttons["open-thread-81"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["open-thread-81"].label.contains("就在小桥旁边"))
        let detail = XCTAttachment(screenshot: app.screenshot()); detail.name = "COBO 微博正文"; detail.lifetime = .keepAlways; add(detail)
        app.navigationBars["微博正文"].buttons.firstMatch.tap()
        profile.tap()
        XCTAssertTrue(app.navigationBars["我"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["纯本地模式"].exists); XCTAssertTrue(app.buttons["登录微博"].exists)
        let account = XCTAttachment(screenshot: app.screenshot()); account.name = "COBO 个人中心"; account.lifetime = .keepAlways; add(account)
        app.buttons["自定义底栏"].tap()
        let settings = app.navigationBars["自定义底栏"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        feed.tap(); profile.tap()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
    }

    @MainActor func testClosingDiscoverSearchKeepsTrendsInPlace() throws {
        let app = try launch()
        app.buttons["搜索与发现"].tap()
        let field = app.textFields["discover-search"], trends = app.staticTexts["实时热搜"]
        let close = app.buttons["discover-close-search"], keyboard = app.keyboards.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5)); XCTAssertTrue(trends.waitForExistence(timeout: 5))
        let initialGap = trends.frame.minY - field.frame.maxY

        field.tap()
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5)); XCTAssertTrue(close.isHittable)
        XCTAssertEqual(trends.frame.minY - field.frame.maxY, initialGap, accuracy: 2)

        close.tap()
        XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5)); XCTAssertFalse(close.exists)
        XCTAssertTrue(trends.isHittable)
        XCTAssertEqual(trends.frame.minY - field.frame.maxY, initialGap, accuracy: 2)
    }

    @MainActor func testCustomOrderAndPinnedShortcut() throws {
        let app = try launch(order: "publish,profile,feed,messages", shortcut: "discover", appearance: "dark")
        let tabs = app.tabBars.buttons, profile = tabs["我"], feed = tabs["微博"], messages = tabs["消息"]
        let shortcut = tabs["发现"]
        XCTAssertLessThan(profile.frame.midX, feed.frame.midX); XCTAssertLessThan(feed.frame.midX, messages.frame.midX)
        XCTAssertLessThan(messages.frame.midX, shortcut.frame.midX)
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "COBO 夜间自定义底栏"; image.lifetime = .keepAlways; add(image)
        messages.tap(); XCTAssertTrue(app.navigationBars["消息"].waitForExistence(timeout: 5))
        shortcut.tap()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
        app.terminate()

        let savedApp = try launch(shortcut: "saved")
        savedApp.tabBars.buttons["本地收藏"].tap()
        XCTAssertTrue(savedApp.navigationBars["本地收藏"].waitForExistence(timeout: 5))
    }
}
