import XCTest

final class FeedUITests: XCTestCase {
    @MainActor private func sampleApp(probe: Bool = false) -> XCUIApplication {
        let app = XCUIApplication(); app.launchArguments = probe ? ["-sample-feed", "-measure-scroll"] : ["-sample-feed"]; app.launch()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor func testDetailBookmarkAndGallery() {
        let app = sampleApp()
        app.buttons["open-post-1000"].tap()
        XCTAssertTrue(app.navigationBars["微博正文"].waitForExistence(timeout: 5))
        app.buttons["本地收藏"].tap()
        XCTAssertTrue(app.buttons["取消本地收藏"].exists)
        app.buttons["查看第 1 张图片"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["1 / 1"].waitForExistence(timeout: 3))
        app.buttons["关闭"].tap()
        app.tabBars.buttons["我"].tap()
        app.buttons.containing(NSPredicate(format: "label CONTAINS %@", "本地收藏（1）")).firstMatch.tap()
        XCTAssertTrue(app.buttons["open-post-1000"].waitForExistence(timeout: 3))
    }

    @MainActor func testFeedScrollPerformance() throws {
        let app = sampleApp(probe: true), feed = app.collectionViews["post-list"]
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
}
