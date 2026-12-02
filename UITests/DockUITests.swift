import XCTest

final class DockUITests: XCTestCase {
    @MainActor private func launch(order: String = "messages,feed,profile,publish", shortcut: String = "refresh", appearance: String = "light", refreshedPage: Bool = false) throws -> XCUIApplication {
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
        XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 12))
        return app
    }

    @MainActor func testDoubleTapReloadsFeedInEitherDockPosition() throws {
        for order in ["messages,feed,profile,publish", "messages,publish,profile,feed"] {
            let app = try launch(order: order, refreshedPage: true), feed = app.buttons["dock-feed"]
            feed.tap(); XCTAssertTrue(app.buttons["open-post-720"].exists)
            app.buttons["dock-profile"].tap(); feed.doubleTap()
            XCTAssertTrue(app.buttons["open-post-900"].waitForExistence(timeout: 5)); app.terminate()
        }
    }

    @MainActor func testSingleTapOpensFeedWithoutRefreshing() throws {
        let app = try launch(refreshedPage: true), feed = app.buttons["dock-feed"]
        app.buttons["dock-messages"].tap(); feed.tap()
        XCTAssertTrue(feed.isSelected); XCTAssertTrue(app.buttons["open-post-720"].isHittable)
        XCTAssertFalse(app.buttons["open-post-900"].exists)
    }

    @MainActor func testNativeTabBarDragsAcrossReorderedTabsWithoutPublishing() throws {
        let app = try launch(order: "feed,publish,profile,messages")
        let tabs = app.tabBars.buttons, feed = tabs["dock-feed"], profile = tabs["dock-profile"]
        let center = CGVector(dx: 0.5, dy: 0.5)
        let start = feed.coordinate(withNormalizedOffset: center), end = profile.coordinate(withNormalizedOffset: center)
        XCTAssertTrue(feed.isSelected)
        start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(app.navigationBars["我"].waitForExistence(timeout: 5)); XCTAssertTrue(profile.isSelected)
        XCTAssertFalse(app.navigationBars["微博官方登录"].exists)
        tabs["dock-publish"].tap()
        let login = app.navigationBars["微博官方登录"]
        XCTAssertTrue(login.waitForExistence(timeout: 5)); login.buttons["取消"].tap()
        XCTAssertTrue(login.waitForNonExistence(timeout: 15)); XCTAssertTrue(profile.isSelected)
    }

    @MainActor func testAppTextSizeResizesFeedAndPersists() throws {
        let app = try launch()
        func select(_ size: String) {
            app.buttons["dock-profile"].tap()
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "应用字号")).firstMatch
            if !picker.isHittable { app.swipeUp() }
            picker.coordinate(withNormalizedOffset: CGVector(dx: 0.88, dy: 0.5)).tap()
            let option = app.buttons[size]
            XCTAssertTrue(option.waitForExistence(timeout: 8)); option.tap(); app.buttons["dock-feed"].tap()
        }
        select("标准"); let normal = app.buttons["open-post-720"].frame.height
        select("特大"); XCTAssertGreaterThan(app.buttons["open-post-720"].frame.height, normal)
        app.terminate(); app.launch(); XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 6))
        XCTAssertGreaterThan(app.buttons["open-post-720"].frame.height, normal); select("跟随系统")
    }

    @MainActor func testDockDestinationsAndIndependentStacks() throws {
        let app = try launch()
        let messages = app.buttons["dock-messages"], feed = app.buttons["dock-feed"], profile = app.buttons["dock-profile"]
        XCTAssertLessThan(messages.frame.midX, feed.frame.midX); XCTAssertLessThan(feed.frame.midX, profile.frame.midX)
        let publishCenter = app.buttons["dock-publish"].frame.midY
        for tab in [messages, feed, profile] { XCTAssertEqual(tab.frame.midY, publishCenter, accuracy: 3) }
        XCTAssertFalse(app.buttons["dock-shortcut"].exists); XCTAssertFalse(app.buttons["好友圈"].exists)
        let recommended = app.buttons["推荐"], following = app.buttons["关注"]
        XCTAssertGreaterThanOrEqual(recommended.frame.width, 78); XCTAssertGreaterThanOrEqual(following.frame.width, 78)
        following.tap(); XCTAssertTrue(app.buttons["登录微博"].waitForExistence(timeout: 4))
        recommended.tap(); XCTAssertTrue(app.buttons["open-post-720"].waitForExistence(timeout: 4))
        app.buttons["搜索与发现"].tap()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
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
        app.buttons["dock-publish"].tap()
        let login = app.navigationBars["微博官方登录"]
        XCTAssertTrue(login.waitForExistence(timeout: 10))
        login.buttons["取消"].tap()
        XCTAssertTrue(login.waitForNonExistence(timeout: 15))
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
    }

    @MainActor func testCustomOrderAndPinnedShortcut() throws {
        let app = try launch(order: "publish,profile,feed,messages", shortcut: "discover", appearance: "dark")
        let publish = app.buttons["dock-publish"], profile = app.buttons["dock-profile"], feed = app.buttons["dock-feed"], messages = app.buttons["dock-messages"]
        XCTAssertLessThan(publish.frame.midX, profile.frame.midX); XCTAssertLessThan(feed.frame.midX, messages.frame.midX)
        let trailingCenter = messages.frame.midY
        let shortcut = app.buttons["dock-shortcut"]
        for button in [shortcut, publish, profile, feed] { XCTAssertEqual(button.frame.midY, trailingCenter, accuracy: 3) }
        let image = XCTAttachment(screenshot: app.screenshot()); image.name = "COBO 夜间自定义底栏"; image.lifetime = .keepAlways; add(image)
        messages.tap(); XCTAssertTrue(app.navigationBars["消息"].waitForExistence(timeout: 5))
        shortcut.tap()
        XCTAssertTrue(app.navigationBars["发现"].waitForExistence(timeout: 5))
        app.terminate()

        let savedApp = try launch(shortcut: "saved")
        savedApp.buttons["dock-shortcut"].tap()
        XCTAssertTrue(savedApp.navigationBars["本地收藏"].waitForExistence(timeout: 5))
    }
}
