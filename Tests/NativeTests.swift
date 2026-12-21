import XCTest
import UIKit
import WebKit
@testable import CoboNative

final class NativeTests: XCTestCase {
    func testInboxAndChatUseTheRightParticipantsAvatar() throws {
        let peer: JSONObject = ["id": 42, "screen_name": "对话者", "profile_image_url": "//fixture.invalid/peer.jpg"]
        let direct = try XCTUnwrap(Conversation(["user": peer]))
        let group = try XCTUnwrap(Conversation(["scheme": "weibo://chat?gid=7", "group_avatar": "//fixture.invalid/group.jpg", "group_name": "群聊"]))
        XCTAssertEqual(direct.avatar?.absoluteString, "https://fixture.invalid/peer.jpg")
        XCTAssertEqual(group.avatar?.lastPathComponent, "group.jpg")
        let sparse = try XCTUnwrap(ChatEntry(["id": 1, "sender_id": 42]))
        XCTAssertEqual(sparse.avatar(in: direct), direct.avatar); XCTAssertNil(sparse.avatar(in: group))
        let member = try XCTUnwrap(ChatEntry(["id": 2, "from_user": peer]))
        XCTAssertEqual(member.senderName, "对话者"); XCTAssertEqual(member.avatar(in: group), direct.avatar)
        let listed = try XCTUnwrap(ChatEntry(["id": 4, "sender_id": 42], users: ["42": peer]))
        XCTAssertEqual(listed.avatar(in: group), direct.avatar); XCTAssertEqual(listed.senderName, "对话者")
        let outgoing = try XCTUnwrap(ChatEntry(["id": 3, "sender_id": 99]))
        XCTAssertNil(outgoing.avatar(in: direct)); XCTAssertNil(Conversation(["user": ["id": 7]])?.avatar)
    }

    func testInteractionsLoadCommentsAndMentionsWithDesktopPagination() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [InteractionContract.self]
        let api = WeiboAPI(configuration: config)
        let first = try await api.interactions(.comments, cursor: nil)
        XCTAssertEqual(first.next, "7000")
        XCTAssertEqual(first.items.map(\.id), ["7001"])
        XCTAssertEqual(first.items.first?.action, "回复了你的评论")
        XCTAssertEqual(first.items.first?.replyText, "原评论")
        XCTAssertEqual(first.items.first?.post?.id, "5000")

        let last = try await api.interactions(.comments, cursor: first.next)
        XCTAssertTrue(last.items.isEmpty)
        XCTAssertNil(last.next)
        let postMentions = try await api.interactions(.postMentions, cursor: nil)
        XCTAssertEqual(postMentions.items.first?.post?.id, "5001")
        let commentMentions = try await api.interactions(.commentMentions, cursor: nil)
        XCTAssertEqual(commentMentions.items.first?.text, "提到了你")
        XCTAssertNil(commentMentions.items.first?.post)
    }

    func testTimelineFiltersMatchHiddenPostsAuthorsAndQuotedKeywords() throws {
        let post = try XCTUnwrap(Post(["id": 1, "text": "新作品", "user": ["id": 2], "retweeted_status": ["id": 4, "text": "Swift 新闻", "user": ["id": 3]]]))
        var filters = TimelineFilters()
        XCTAssertTrue(filters.allows(post))
        filters.posts["1"] = "新作品"
        XCTAssertFalse(filters.allows(post))
        filters.posts.removeAll()
        filters.authors["2"] = "博主"
        XCTAssertFalse(filters.allows(post))
        filters.authors = ["3": "原作者"]
        XCTAssertFalse(filters.allows(post))
        filters.authors.removeAll()
        filters.addKeyword(" SWIFT ")
        filters.addKeyword("swift")
        filters.addKeyword(" ")
        XCTAssertEqual(filters.keywords, ["SWIFT"])
        XCTAssertFalse(filters.allows(post))
        let encoded = try JSONEncoder().encode(filters)
        XCTAssertFalse(try JSONDecoder().decode(TimelineFilters.self, from: encoded).allows(post))
    }

    func testTimelinePositionRestoresChannelAndPostFromStorage() throws {
        let post = try XCTUnwrap(Post(["id": 42, "text": "上次读到这里"]))
        let position = TimelinePosition(channel: "following", post: post)
        let restored = try JSONDecoder().decode(TimelinePosition.self, from: JSONEncoder().encode(position))
        XCTAssertEqual(restored.feed, .following)
        XCTAssertEqual(restored.post.id, "42")
        XCTAssertEqual(restored.post.body.text, "上次读到这里")
    }

    func testPhotoGridHeightIsStableBetweenListMeasurementPasses() {
        for (columns, count) in [(1, 1), (2, 4), (3, 9)] {
            let grid = PostPhotoGrid(columns: columns)
            let first = grid.geometry(width: 350, count: count), next = grid.geometry(width: 350 + 1.0 / 3, count: count)
            XCTAssertEqual(first.size, next.size); XCTAssertEqual(first.tile, next.tile)
            XCTAssertEqual(first.size.height, first.tile.height * CGFloat(columns) + CGFloat(columns - 1) * 3)
            XCTAssertLessThanOrEqual(first.tile.width * CGFloat(columns) + CGFloat(columns - 1) * 3, first.size.width)
            XCTAssertEqual(grid.geometry(width: 760, count: count).size.width, 500)
        }
    }

    func testCardsKeepLargeIDsQuotesAndThumbnails() throws {
        let value = try JSONSerialization.jsonObject(with: Data(#"{"cards":[{"card_group":[{"mblog":{"id":9007199254740993,"text":"A<br>摄影 &amp; <img alt='[笑]' src='x'>","user":{"id":1,"screen_name":"张三"},"retweeted_status":{"id":2,"text":"原文"},"pics":[{"url":"//wx1.sinaimg.cn/thumb/p.jpg","large":{"url":"https://wx1.sinaimg.cn/large/p.jpg"}}]}},{"mblog":{"id":4,"mark":"foo|WeiboADNatural"}}]}],"cardlistInfo":{"since_id":9007199254740995}}"#.utf8)) as! JSONObject
        let page = FeedParser.parse(value, feed: .recommended, cursor: nil)
        XCTAssertEqual(page.items.map(\.id), ["9007199254740993"]); XCTAssertEqual(page.next, "9007199254740995")
        let post = try XCTUnwrap(page.items.first)
        XCTAssertEqual(post.body.text, "A\n摄影 & [笑]"); XCTAssertEqual(post.quote?.text, "原文")
        XCTAssertEqual(post.quotedPost?.id, "2"); XCTAssertEqual(post.quotedPost?.body.text, "原文")
        XCTAssertTrue(post.body.pictures.first?.thumbnail.absoluteString.contains("/thumb/") == true)
        XCTAssertTrue(post.body.pictures.first?.original.absoluteString.contains("/large/") == true)
        XCTAssertEqual(Markup.text("&#x1f600; &lt;你好&gt;"), "😀 <你好>")
    }

    func testVideoCoverUsesFirstValidSourceAndOnlyForPlayableMedia() {
        let stream = "https://fixture.invalid/video.mp4", cover = "https://fixture.invalid/cover.jpg"
        func body(_ fields: JSONObject, withPhoto: Bool = false) -> PostBody {
            let page = fields.merging(["media_info": ["stream_url": stream]]) { current, _ in current }
            return PostBody(["page_info": page, "pics": withPhoto ? [["url": cover]] : []])
        }
        XCTAssertEqual(body(["page_pic": ["url": cover], "pic": "https://fixture.invalid/other.jpg"]).videoPoster?.absoluteString, cover)
        XCTAssertEqual(body(["page_pic": " //fixture.invalid/cover.jpg "]).videoPoster?.absoluteString, cover)
        XCTAssertEqual(body(["page_pic": "invalid", "media_info": ["mp4_hd_url": stream, "pic_info": ["pic_middle": ["url": cover]]]]).videoPoster?.absoluteString, cover)
        for key in ["pic", "thumb_pic"] { XCTAssertEqual(body([key: cover]).videoPoster?.absoluteString, cover) }
        XCTAssertEqual(body([:], withPhoto: true).videoPoster?.absoluteString, cover)
        XCTAssertNil(body([:]).videoPoster); XCTAssertEqual(body([:]).video?.absoluteString, stream)
        XCTAssertNil(PostBody(["page_info": ["page_pic": cover]]).videoPoster)
    }

    func testQuotedVideoAndLegacySavedVideoDecode() throws {
        let stream = "https://fixture.invalid/video.mp4", poster = "https://fixture.invalid/poster.jpg"
        let media: JSONObject = ["playback_list": [["play_info": ["url": stream]]]]
        let page: JSONObject = ["page_pic": poster, "media_info": media, "page_title": "<b>周末</b>"]
        let post = try XCTUnwrap(Post(["id": "1", "retweeted_status": ["page_info": page]]))
        XCTAssertNil(post.body.video); XCTAssertEqual(post.quote?.video?.absoluteString, stream)
        XCTAssertEqual(post.quote?.videoPoster?.absoluteString, poster); XCTAssertEqual(post.quote?.videoTitle, "周末")
        var encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(post)) as? JSONObject)
        var quote = encoded.object("quote"); quote.removeValue(forKey: "videoPoster"); quote.removeValue(forKey: "videoTitle"); encoded["quote"] = quote
        let restored = try JSONDecoder().decode(Post.self, from: JSONSerialization.data(withJSONObject: encoded))
        XCTAssertEqual(restored.quote?.video, post.quote?.video); XCTAssertNil(restored.quote?.videoPoster)
    }

    func testTimelineVideoKeepsRealPostersWhenTheStreamIsOnlyInDetail() throws {
        let poster = "https://fixture.invalid/from-card.jpg", alternate = "https://fixture.invalid/from-page.jpg"
        let page: JSONObject = ["object_type": "video", "page_pic": "https://fixture.invalid/timeline_card_small_video.png", "card_info": ["pic_url": poster], "pic_info": ["pic_big": ["url": alternate]]]
        let media = try XCTUnwrap(PostBody(["page_info": page]).videoMedia)
        XCTAssertNil(media.stream); XCTAssertEqual(media.posters.map(\.absoluteString), [poster, alternate])
        XCTAssertNil(PostBody(["page_info": ["object_type": "article", "media_pic_url": poster]]).videoMedia)
    }

    func testVideoLookupSharesTheStatusResponseWithoutMixingQuotedMedia() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let api = WeiboAPI(configuration: config)
        async let first = api.videoMedia(for: "123", quoted: false)
        async let second = api.videoMedia(for: "123", quoted: true)
        let (original, quote) = try await (first, second)
        let outer = try XCTUnwrap(original?.posters.first), inner = try XCTUnwrap(quote?.posters.first)
        XCTAssertEqual(outer.lastPathComponent, "main.jpg"); XCTAssertEqual(inner.lastPathComponent, "quoted.jpg")
        XCTAssertEqual(outer.deletingLastPathComponent(), inner.deletingLastPathComponent())
        let cached = try await api.videoMedia(for: "123", quoted: true)
        XCTAssertEqual(cached, quote)
        let fresh = try await api.detail(XCTUnwrap(Post(["id": "123"])))
        let afterOpening = try await api.videoMedia(for: "123", quoted: false)
        XCTAssertEqual(afterOpening, fresh.body.videoMedia)
    }

    func testPagingConventions() {
        let data: JSONObject = ["statuses": [["id": 6]], "max_id": "9"]
        XCTAssertEqual(FeedParser.parse(data, feed: .following, cursor: nil).next, "9")
        XCTAssertNil(FeedParser.parse(data, feed: .following, cursor: "9").next)
        XCTAssertEqual(FeedParser.parse(["cards": [["mblog": ["id": 9]]]], feed: .search("摄影"), cursor: "2").next, "3")
        XCTAssertNil(FeedParser.parse([:], feed: .search("摄影"), cursor: nil).next)
        XCTAssertNil("javascript:alert(1)".mediaURL)
    }

    func testDetailLinksAreNativeAndExcludeNonWebSchemes() {
        let body = PostBody(["text": "点 <a href='/u/42'>@名字</a>，<a href='javascript:noop()'>其他</a>。"])
        XCTAssertEqual(String(body.detailText.characters), "点 @名字，其他。")
        XCTAssertEqual(body.runs?.compactMap(\.link).map(\.absoluteString), ["https://m.weibo.cn/u/42"])
    }

    func testRichRunsKeepMentionTopicURLAndInlineEmotions() throws {
        let html = "@用户 #城市散步# https://t.cn/Ab1。<br><a href='/u/42'>@作者</a> [点赞]<img alt='[自定义]' src='//fixture.invalid/face.png'><a href='javascript:foo'>@不可点</a>"
        let body = PostBody(["text": html]), runs = try XCTUnwrap(body.runs)
        XCTAssertEqual(runs.map(\.text).joined(), body.text)
        XCTAssertEqual(runs.compactMap(\.link).map(\.host), ["m.weibo.cn", "m.weibo.cn", "t.cn", "m.weibo.cn"])
        XCTAssertEqual(runs.filter { $0.emoji != nil }.map(\.text), ["[点赞]", "[自定义]"])
        XCTAssertNil(runs.last?.link); XCTAssertEqual(runs.first { $0.text == "[自定义]" }?.emoji?.scheme, "https")
    }

    func testPictureFallbackPreservesLiveAttachmentOrderAndSkipsGIFVideo() throws {
        let infos: JSONObject = ["photo": ["largest": ["url": "//fixture.invalid/a.jpg"], "type": "livephoto", "video": "//livephoto.us.sinaimg.cn/live.mov"], "gif": ["url": "//fixture.invalid/a.gif", "type": "gif", "video": "//fixture.invalid/a.mp4"]]
        let body = PostBody(["pics": [[:]], "pic_ids": ["gif", "photo", "extra"], "pic_infos": infos])
        XCTAssertEqual(body.pictures.map(\.original.lastPathComponent), ["a.gif", "a.jpg", "extra.jpg"])
        XCTAssertNil(body.pictures[0].live)
        let live = try XCTUnwrap(body.pictures[1].live)
        XCTAssertEqual(live.host, "video.weibo.com"); XCTAssertEqual(URLComponents(url: live, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "https://livephoto.us.sinaimg.cn/live.mov")
    }

    func testLiveClipKeepsTheMovieUntilPlaybackEnds() async throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), data = Data([1, 2, 3])
        try data.write(to: source); defer { try? FileManager.default.removeItem(at: source) }
        var clip: LiveClip? = try await ImagePipeline.shared.liveClip(source)
        let file = try XCTUnwrap(clip?.file)
        XCTAssertEqual(file.pathExtension, "mov"); XCTAssertEqual(try Data(contentsOf: file), data)
        clip = nil; XCTAssertFalse(FileManager.default.fileExists(atPath: file.path)); XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testHistoryUsesDesktopScopeAndKeepsVersionsWithSamePostID() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let api = WeiboAPI(configuration: config)
        let mobile = try XCTUnwrap(HTTPCookie(properties: [.name: "SUB", .value: "mobile", .domain: ".weibo.cn", .path: "/"]))
        let desktop = try XCTUnwrap(HTTPCookie(properties: [.name: "SUB", .value: "desktop", .domain: ".weibo.com", .path: "/"]))
        await api.install([mobile, desktop])
        let history = try await api.editHistory(mid: "456", cursor: nil)
        XCTAssertNil(history.next); XCTAssertEqual(Set(history.items.map(\.id)).count, 2)
        XCTAssertEqual(history.items.first?.body.pictures.first?.original.lastPathComponent, "photo.jpg"); XCTAssertEqual(history.items.last?.note, "修改可见范围")
    }

    @MainActor func testPagerDeduplicatesAndStopsCycles() async {
        let model = Pager<Post>(), first = Post(["id": "a"])!, second = Post(["id": "b"])!
        await model.load(first: true) { _ in Page(items: [first, first], next: "one") }
        await model.load(first: false) { _ in Page(items: [first, second], next: "one") }
        XCTAssertEqual(model.items.map(\.id), ["a", "b"]); XCTAssertNil(model.cursor)
        await model.load(first: true) { _ in throw ServiceError.invalid }
        XCTAssertEqual(model.items.count, 2); XCTAssertNotNil(model.error)
    }

    @MainActor func testPagerShowsCachedFeedWhileFetchingFreshFirstPage() async {
        let model = Pager<Post>(), cached = Post(["id": "cached"])!, fresh = Post(["id": "fresh"])!
        await model.load(first: true, restore: { Page(items: [cached], next: "cached-cursor") }) { cursor in
            XCTAssertEqual(model.items.map(\.id), ["cached"])
            XCTAssertNil(model.cursor)
            XCTAssertNil(cursor)
            return Page(items: [fresh], next: "fresh-cursor")
        }
        XCTAssertEqual(model.items.map(\.id), ["fresh"])
        XCTAssertEqual(model.cursor, "fresh-cursor")
    }

    @MainActor func testPagerKeepsCachedFeedWhenFirstRequestFails() async {
        let model = Pager<Post>(), cached = Post(["id": "cached"])!
        await model.load(first: true, restore: { Page(items: [cached], next: nil) }) { _ in
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertEqual(model.items.map(\.id), ["cached"])
        XCTAssertNotNil(model.error)
        XCTAssertTrue(model.failedFirst)
    }

    @MainActor func testSupersededRequestCannotReplaceRefreshedFeed() async {
        let model = Pager<Post>()
        var pending: CheckedContinuation<Page<Post>, Never>?
        let obsolete = Task { await model.load(first: true) { _ in await withCheckedContinuation { pending = $0 } } }
        while pending == nil { await Task.yield() }
        await model.load(first: true) { _ in Page(items: [Post(["id": 2])!], next: nil) }
        pending?.resume(returning: Page(items: [Post(["id": 1])!], next: "wrong")); await obsolete.value
        XCTAssertEqual(model.items.map(\.id), ["2"]); XCTAssertNil(model.cursor); XCTAssertFalse(model.loading)
    }

    @MainActor func testForegroundRefreshKeepsPostsOnFailureAndManualRefreshBypassesThrottle() async {
        let model = Pager<Post>(), old = Post(["id": "old"])!, fresh = Post(["id": "fresh"])!
        await model.refresh { _ in Page(items: [old], next: "old-cursor") }
        await model.refresh(foreground: true) { cursor in
            XCTAssertNil(cursor)
            XCTAssertEqual(model.items.map(\.id), ["old"])
            throw URLError(.notConnectedToInternet)
        }
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.cursor, "old-cursor")
        await model.refresh(foreground: true) { _ in
            XCTFail("Repeated foreground refresh should be throttled")
            return Page(items: [], next: nil)
        }
        await model.refresh { _ in Page(items: [fresh], next: nil) }
        XCTAssertEqual(model.items.map(\.id), ["fresh"])
        XCTAssertNil(model.error)
    }

    func testHomeDockScrollMinimizesUntilIntentionalReverseScroll() {
        let dock = HomeDockScroll()
        dock.isDragging = true
        dock.update(from: 0, to: 10)
        XCTAssertFalse(dock.isMinimized)
        dock.update(from: 10, to: 22)
        XCTAssertTrue(dock.isMinimized)
        dock.isDragging = false
        dock.update(from: 22, to: 200)
        dock.update(from: 200, to: 190)
        XCTAssertTrue(dock.isMinimized)
        dock.isDragging = true
        dock.update(from: 190, to: 184)
        XCTAssertTrue(dock.isMinimized)
        dock.update(from: 184, to: 172)
        XCTAssertFalse(dock.isMinimized)
        XCTAssertTrue(dock.keepsDockExpanded)
        dock.finishScrolling()
        XCTAssertFalse(dock.keepsDockExpanded)
        XCTAssertFalse(dock.isMinimized)
        dock.update(from: 172, to: 210)
        XCTAssertTrue(dock.isMinimized)
        dock.update(from: 210, to: 0)
        XCTAssertFalse(dock.isMinimized)
        XCTAssertTrue(dock.keepsDockExpanded)
        dock.reset()
        XCTAssertFalse(dock.keepsDockExpanded)
    }

    @MainActor func testOverlappingFirstPageRefreshesCoalesce() async {
        let model = Pager<Post>()
        var pending: CheckedContinuation<Page<Post>, Never>?
        let running = Task { await model.refresh { _ in await withCheckedContinuation { pending = $0 } } }
        while pending == nil { await Task.yield() }
        await model.refresh(foreground: true) { _ in
            XCTFail("Foreground refresh should reuse the in-progress first page")
            return Page(items: [], next: nil)
        }
        pending?.resume(returning: Page(items: [Post(["id": "fresh"])!], next: nil))
        await running.value
        XCTAssertEqual(model.items.map(\.id), ["fresh"])
    }

    func testOnlyHomeFirstPagesRevalidateHTTPResponses() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let api = WeiboAPI(configuration: config)
        for feed in [Feed.recommended, .following] {
            let first = try await api.feed(feed, cursor: nil)
            let next = try await api.feed(feed, cursor: "older")
            XCTAssertEqual(first.items.first?.body.text, "revalidate")
            XCTAssertEqual(next.items.first?.body.text, "default")
        }
    }

    func testLibraryScopesAndRevisions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let disk = LibraryDisk(folder: folder)
        try await disk.store(Library(draft: "自己的草稿"), scope: "123", revision: 2)
        try await disk.store(Library(draft: "过时"), scope: "123", revision: 1)
        let own = await disk.read("123"), guest = await disk.read("guest")
        XCTAssertEqual(own.draft, "自己的草稿"); XCTAssertTrue(guest.draft.isEmpty)
    }

    func testFeedSnapshotPreservesCursorAndExpires() async {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = FeedCache(folder: folder), page = Page(items: [Post(["id": 123])!], next: "456")
        await cache.store(page, scope: "uid1", key: "following")
        await cache.store(page, scope: "uid1", key: "circle", date: .distantPast)
        let restored = await cache.read(scope: "uid1", key: "following"), other = await cache.read(scope: "uid2", key: "following"), expired = await cache.read(scope: "uid1", key: "circle")
        XCTAssertEqual(restored?.items.first?.id, "123"); XCTAssertEqual(restored?.next, "456"); XCTAssertNil(other); XCTAssertNil(expired)
    }

    func testAPIReportsAuthAndPreservesSearchTerm() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [StubProtocol.self]
        let api = WeiboAPI(configuration: config)
        let page = try await api.feed(.search("旅行 & C++"), cursor: nil)
        XCTAssertEqual(page.items.first?.body.text, "100103type=1&q=旅行 & C++")
        do { _ = try await api.account(); XCTFail("Should require login") } catch ServiceError.signIn {}
        XCTAssertEqual(WeiboAPI.form(["content": "A+B & C"]), "content=A%2BB%20%26%20C")
    }

    func testWebCookieHandoffValidatesTheMobileAccount() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [LoginContract.self]
        let api = WeiboAPI(configuration: config)
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "SUB", .value: "fixture-session", .domain: ".weibo.cn", .path: "/", .secure: "TRUE"]))
        await api.install([cookie]); let account = try await api.account()
        XCTAssertEqual(account.uid, "42")
        await api.stop()
    }

    @MainActor func testVerifiedSessionRestoresOfflineOnlyWithSameCookieAndClearsOnLogout() async throws {
        let name = UUID().uuidString, web = WKWebsiteDataStore.nonPersistent(), defaults = UserDefaults(suiteName: name)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name), disk = LibraryDisk(folder: folder)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: folder) }
        func makeClient(_ transport: URLProtocol.Type) -> Client {
            Client(webStore: web, defaults: defaults, disk: disk) {
                let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [transport]; return WeiboAPI(configuration: config)
            }
        }
        let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "SUB", .value: "fixture-session", .domain: ".weibo.cn", .path: "/", .secure: "TRUE"]))
        await web.httpCookieStore.setCookie(cookie)
        let signed = makeClient(LoginContract.self); signed.loginSheet = true; try await signed.confirmLogin()
        XCTAssertEqual(signed.uid, "42"); XCTAssertFalse(signed.loginSheet)
        try await disk.store(Library(draft: "属于 42"), scope: "42", revision: 1)
        let offline = makeClient(OfflineContract.self); await offline.start()
        XCTAssertEqual(offline.uid, "42"); XCTAssertEqual(offline.library.draft, "属于 42")
        let changed = try XCTUnwrap(HTTPCookie(properties: [.name: "SUB", .value: "different-session", .domain: ".weibo.cn", .path: "/", .secure: "TRUE"]))
        await web.httpCookieStore.setCookie(changed)
        let other = makeClient(OfflineContract.self); await other.start()
        XCTAssertNil(other.uid); XCTAssertTrue(other.library.draft.isEmpty)
        await signed.signOut(); XCTAssertNil(signed.uid)
        let cookies = await web.httpCookieStore.allCookies(); XCTAssertNil(Client.sessionFingerprint(cookies))
        XCTAssertNil(defaults.object(forKey: "verifiedMobileSession"))
    }

    @MainActor func testLoginScopeAndTrustedLandingPages() async throws {
        XCTAssertTrue(LoginNavigation.trusted(URL(string: "https://passport.weibo.com/sso/signin")))
        XCTAssertTrue(LoginNavigation.landing(URL(string: "https://m.weibo.cn/")))
        for value in ["https://passport.weibo.cn/signin/login", "https://security.weibo.com/captcha", "https://m.weibo.cn.evil.invalid/", "http://m.weibo.cn/", "https://m.weibo.cn:4433/", "https://evil.invalid@m.weibo.cn/"] {
            XCTAssertFalse(LoginNavigation.landing(URL(string: value)))
        }
        for (domain, path) in [(".weibo.com", "/"), ("passport.weibo.cn", "/"), (".weibo.cn", "/signin")] {
            let cookie = try XCTUnwrap(HTTPCookie(properties: [.name: "SUB", .value: "fixture-session", .domain: domain, .path: path, .secure: "TRUE"]))
            XCTAssertNil(Client.sessionFingerprint([cookie]))
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [LoginContract.self]
            let api = WeiboAPI(configuration: config); await api.install([cookie])
            do { _ = try await api.account(); XCTFail("不应跨 Cookie 作用域登录") } catch ServiceError.signIn {}
            await api.stop()
        }
    }

    @MainActor func testLoginDoesNotReportReplacedNavigationAsFailure() {
        let web = WKWebView(), interrupted = NSError(domain: "WebKitErrorDomain", code: 102, userInfo: [NSLocalizedDescriptionKey: "帧框加载已中断"])
        var messages: [String] = []
        let coordinator = LoginWebView.Coordinator(ready: { XCTFail("尚未验证会话") }, failed: { messages.append($0) })
        coordinator.webView(web, didFailProvisionalNavigation: nil, withError: interrupted)
        coordinator.webView(web, didFailProvisionalNavigation: nil, withError: URLError(.cancelled))
        coordinator.webView(web, didFail: nil, withError: interrupted)
        XCTAssertEqual(messages, [])
        for error in [URLError(.notConnectedToInternet) as NSError, NSError(domain: NSURLErrorDomain, code: 102), NSError(domain: "WebKitErrorDomain", code: 101), NSError(domain: "Other", code: NSURLErrorCancelled)] {
            coordinator.webView(web, didFailProvisionalNavigation: nil, withError: error)
            XCTAssertEqual(messages.last, error.localizedDescription)
        }
        let timedOut = URLError(.timedOut)
        coordinator.webView(web, didFail: nil, withError: timedOut)
        XCTAssertEqual(messages.last, timedOut.localizedDescription)
    }

    func testLoginVerificationLinkRequiresTrustedSourceAndSingleTrustedDestination() {
        let source = LoginNavigation.entry, target = "https://security.weibo.com/captcha/step2"
        let valid = URL(string: "weibo://browser?url=" + target)
        XCTAssertEqual(LoginNavigation.verificationAction(valid, from: source), .open(URL(string: target)!))
        XCTAssertNil(LoginNavigation.verificationAction(valid, from: URL(string: "https://example.org/")))
        XCTAssertNil(LoginNavigation.verificationAction(valid, from: nil))
        for link in ["sinaweibo://browser/close", "sinaweibo://verify?type=close"] {
            XCTAssertEqual(LoginNavigation.verificationAction(URL(string: link), from: source), .finish)
            XCTAssertNil(LoginNavigation.verificationAction(URL(string: link), from: nil))
        }
        for link in ["sinaweibo://browser?url=https://example.org/", "sinaweibo://browser?url=http://passport.weibo.cn/", "sinaweibo://browser?url=\(target)&url=\(target)", "sinaweibo://browser/other?url=\(target)", "other://browser?url=\(target)"] {
            XCTAssertNil(LoginNavigation.verificationAction(URL(string: link), from: source), link)
        }
    }

    @MainActor func testLoginOpensWrappedVerificationInCurrentWebView() async throws {
        try await assertVerificationLink("sinaweibo://slidebrowser?url=https%3A%2F%2Fpassport.weibo.cn%2Fsignin%2Fsecondverify%2Findex%3Fid%3D1%26entry%3Dwapsso", opens: "https://passport.weibo.cn/signin/secondverify/index?id=1&entry=wapsso")
    }

    @MainActor func testClosingCaptchaWithoutMobileSessionContinuesOnOfficialSite() async throws {
        try await assertVerificationLink("sinaweibo://browser/close", opens: LoginNavigation.mobileHome.absoluteString)
    }

    @MainActor func testBlockedLoginRedirectOffersRecoveryWithoutLeavingVerification() async throws {
        try await assertVerificationLink("https://example.invalid/return?example=private-example", opens: nil)
    }

    @MainActor func testLoginCanVisitSinaPassportAndReturnToMobileSite() async throws {
        let passport = try XCTUnwrap(URL(string: "https://passport.sina.cn/"))
        XCTAssertTrue(LoginNavigation.allowsWebNavigation(passport))
        XCTAssertFalse(LoginNavigation.landing(passport))

        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = LoginRequestRecorder(frame: .zero, configuration: config)
        var requests: [URLRequest] = []
        web.onRequest = { requests.append($0) }
        let coordinator = LoginWebView.Coordinator(ready: { XCTFail("仅访问通行证页面不代表已登录") }, failed: { XCTFail($0) })
        coordinator.load(LoginNavigation.Visit(page: .signIn), in: web)
        coordinator.load(LoginNavigation.Visit(page: .mobileHome), in: web)

        XCTAssertEqual(requests.map(\.url), [LoginNavigation.entry, LoginNavigation.mobileHome])
    }

    func testSinaPassportIsOnlyAWebNavigationDestination() throws {
        let passport = try XCTUnwrap(URL(string: "https://passport.sina.cn:443/"))
        XCTAssertTrue(LoginNavigation.allowsWebNavigation(passport))
        for address in ["http://passport.sina.cn/", "https://passport.sina.cn:8443/", "https://user@passport.sina.cn/", "https://www.sina.cn/", "https://sub.passport.sina.cn/"] {
            XCTAssertFalse(LoginNavigation.allowsWebNavigation(URL(string: address)), address)
        }
        XCTAssertFalse(LoginNavigation.landing(passport))
        XCTAssertNil(LoginNavigation.verificationAction(URL(string: "sinaweibo://browser/close"), from: passport))
    }

    @MainActor func testManualRecoveryVisitsMobileSiteOnceWithoutResubmittingLogin() {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = LoginRequestRecorder(frame: .zero, configuration: config)
        var requests: [URLRequest] = []
        web.onRequest = { requests.append($0) }
        let coordinator = LoginWebView.Coordinator(ready: { XCTFail("打开移动站不等于登录成功") }, failed: { XCTFail($0) })
        let recovery = LoginNavigation.Visit(page: .mobileHome)
        coordinator.load(recovery, in: web); coordinator.load(recovery, in: web)
        coordinator.load(LoginNavigation.Visit(page: .signIn), in: web)
        XCTAssertEqual(requests.map(\.url), [LoginNavigation.mobileHome, LoginNavigation.entry])
        XCTAssertTrue(requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
    }

    @MainActor private func assertVerificationLink(_ link: String, opens expected: String?) async throws {
        var page: LoginRequestRecorder?
        for _ in 0..<2 {
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
            let candidate = LoginRequestRecorder(frame: .zero, configuration: config)
            candidate.loadSimulatedRequest(URLRequest(url: LoginNavigation.entry), responseHTML: "<html><body>验证</body></html>")
            let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "URL == %@ AND loading == NO", LoginNavigation.entry as NSURL), object: candidate)
            if await XCTWaiter.fulfillment(of: [loaded], timeout: 60) == .completed { page = candidate; break }
            candidate.stopLoading()
        }
        let web = try XCTUnwrap(page, "WebKit 未能载入本地模拟登录页")
        let handled = expectation(description: "处理验证跳转或提示如何继续")
        web.onRequest = { request in
            guard let expected else { return XCTFail("不应加载被拒绝的地址") }
            XCTAssertEqual(request.url?.absoluteString, expected); handled.fulfill()
        }
        let coordinator = LoginWebView.Coordinator(ready: { XCTFail("验证前不能登录") }, failed: { message in
            guard expected == nil else { return XCTFail(message) }
            XCTAssertTrue(message.contains("继续到微博移动站")); XCTAssertFalse(message.contains("private-example"))
            handled.fulfill()
        })
        coordinator.web = web; web.navigationDelegate = coordinator; web.uiDelegate = coordinator
        defer { LoginWebView.dismantleUIView(web, coordinator: coordinator) }
        _ = try await web.callAsyncJavaScript("location.href = link; return true", arguments: ["link": link], in: nil, contentWorld: .page)
        await fulfillment(of: [handled], timeout: 10)
        if expected == nil { XCTAssertEqual(web.url, LoginNavigation.entry) }
    }

    @MainActor func testMobileLandingRechecksWhenWebKitFinishesWritingTheCookie() async throws {
        let webStore = WKWebsiteDataStore.nonPersistent(), config = WKWebViewConfiguration()
        config.websiteDataStore = webStore
        let web = WKWebView(frame: .zero, configuration: config), ready = expectation(description: "会话就绪后自动检查")
        ready.assertForOverFulfill = true
        let coordinator = LoginWebView.Coordinator(ready: { ready.fulfill() }, failed: { XCTFail($0) })
        web.loadSimulatedRequest(URLRequest(url: LoginNavigation.mobileHome), responseHTML: "<html><body></body></html>")
        let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "URL == %@ AND loading == NO", LoginNavigation.mobileHome as NSURL), object: web)
        guard await XCTWaiter.fulfillment(of: [landed], timeout: 60) == .completed else { return XCTFail("WebKit 未完成模拟登录页导航：\(String(describing: web.url))") }
        coordinator.web = web; webStore.httpCookieStore.add(coordinator)
        defer { LoginWebView.dismantleUIView(web, coordinator: coordinator) }
        let cookie = try await web.evaluateJavaScript("document.cookie = 'SUB=fixture-session; Path=/; Secure'; document.cookie") as? String
        XCTAssertEqual(cookie, "SUB=fixture-session")
        await fulfillment(of: [ready], timeout: 30)
    }

    @MainActor func testVerifiedWebSessionFinishesWhileStillOnCaptchaPage() async throws {
        let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = Client(webStore: config.websiteDataStore, defaults: defaults) {
            let session = URLSessionConfiguration.ephemeral; session.protocolClasses = [LoginContract.self]; return WeiboAPI(configuration: session)
        }
        client.loginSheet = true
        let verified = expectation(description: "验证码页签发移动站会话后，账号通过校验并退出登录页")
        let coordinator = LoginWebView.Coordinator(ready: {
            Task {
                do { try await client.confirmLogin() } catch { XCTFail(error.localizedDescription) }
                verified.fulfill()
            }
        }, failed: { XCTFail($0) })
        let captchaPage = try XCTUnwrap(URL(string: "https://passport.weibo.cn/signin/secondverify/index"))
        web.loadSimulatedRequest(URLRequest(url: captchaPage), responseHTML: "<html><body>验证完成</body></html>")
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate(format: "URL == %@ AND loading == NO", captchaPage as NSURL), object: web)
        guard await XCTWaiter.fulfillment(of: [loaded], timeout: 60) == .completed else { return XCTFail("验证页面未就绪") }
        coordinator.web = web; config.websiteDataStore.httpCookieStore.add(coordinator)
        defer { LoginWebView.dismantleUIView(web, coordinator: coordinator) }
        let value = try await web.evaluateJavaScript("document.cookie = 'SUB=fixture-session; Domain=weibo.cn; Path=/; Secure'; document.cookie") as? String
        XCTAssertEqual(value, "SUB=fixture-session")
        await fulfillment(of: [verified], timeout: 30)
        XCTAssertEqual(web.url, captchaPage); XCTAssertEqual(client.uid, "42"); XCTAssertFalse(client.loginSheet)
    }

    func testBuildOneLibraryDecodesWithoutLosingData() throws {
        let old = try JSONDecoder().decode(Library.self, from: Data(#"{"saved":[],"history":[],"draft":"旧版草稿"}"#.utf8))
        XCTAssertEqual(old.draft, "旧版草稿"); XCTAssertTrue(old.readLater.isEmpty)
        XCTAssertTrue(old.timelineFilters.posts.isEmpty && old.timelineFilters.authors.isEmpty && old.timelineFilters.keywords.isEmpty)
    }

    func testJPEGDownsamplingCapsPixelCount() async throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 600)).image { context in
            UIColor.orange.setFill(); context.fill(CGRect(x: 0, y: 0, width: 900, height: 600))
        }
        let path = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try XCTUnwrap(image.jpegData(compressionQuality: 0.8)).write(to: path); defer { try? FileManager.default.removeItem(at: path) }
        let thumbnail = try await ImagePipeline.shared.image(path, pixels: 180)
        XCTAssertEqual(thumbnail.cgImage?.width, 180); XCTAssertEqual(thumbnail.cgImage?.height, 120)
    }

    func testAuthenticatedWritesUseSessionTokenAndCorrectForms() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [WriteStub.self]
        let api = WeiboAPI(configuration: config), post = Post(["id": "123", "mid": "456"])!
        try await api.like(post)
        try await api.send(.comment(post), text: "A+B & C", photos: [])
        var child = Reply(["idstr": "789", "user": ["id": "9"]])!
        let reply = try await api.send(.reply(post, child), text: "A+B & C", photos: [])
        XCTAssertEqual(reply?.id, "987"); try await api.like(child); child.liked = true; try await api.like(child)
        try await api.send(.repost(post), text: "转发", photos: [])
        try await api.send(.publish, text: "图片", photos: [Data([1, 2, 3])])
        try await api.follow("42", enabled: false)
    }

    @MainActor func testCommentPagingStopsCleanlyAtEndWithoutError() async throws {
        let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [CommentPagingContract.self]
        let api = WeiboAPI(configuration: config)

        let singlePage = Post(["id": "single-six", "mid": "single-six"])!
        let firstSingle = try await api.comments(singlePage, order: .hot, cursor: nil)
        XCTAssertEqual(firstSingle.items.count, 6)
        XCTAssertNil(firstSingle.next)

        let totalReached = Post(["id": "total-six", "mid": "total-six"])!
        let firstTotal = try await api.comments(totalReached, order: .hot, cursor: nil)
        XCTAssertEqual(firstTotal.items.count, 6)
        XCTAssertNil(firstTotal.next)

        let silentEnd = Post(["id": "silent-end", "mid": "silent-end"])!
        let pager = Pager<Reply>()
        await pager.load(first: true) { try await api.comments(silentEnd, order: .hot, cursor: $0) }
        XCTAssertEqual(pager.items.count, 6)
        XCTAssertEqual(pager.cursor, "600:0")
        await pager.load(first: false) { try await api.comments(silentEnd, order: .hot, cursor: $0) }
        XCTAssertEqual(pager.items.count, 6)
        XCTAssertNil(pager.cursor)
        XCTAssertNil(pager.error)

        let messageEnd = Post(["id": "msg-end", "mid": "msg-end"])!
        let noMore = try await api.comments(messageEnd, order: .hot, cursor: "600:0")
        XCTAssertTrue(noMore.items.isEmpty)
        XCTAssertNil(noMore.next)

        let fetchFailedEnd = Post(["id": "fetch-fail-end", "mid": "fetch-fail-end"])!
        let tailEnd = try await api.comments(fetchFailedEnd, order: .hot, cursor: "600:0")
        XCTAssertTrue(tailEnd.items.isEmpty)
        XCTAssertNil(tailEnd.next)

        let timeEnd = Post(["id": "time-end", "mid": "time-end"])!
        let secondTime = try await api.comments(timeEnd, order: .time, cursor: "2")
        XCTAssertTrue(secondTime.items.isEmpty)
        XCTAssertNil(secondTime.next)

        let childRoot = Reply(["idstr": "child-end", "user": ["id": "1"]])!
        let childTail = try await api.replies(to: childRoot, cursor: "100:0")
        XCTAssertTrue(childTail.items.isEmpty)
        XCTAssertNil(childTail.next)

        let emptyHot = Post(["id": "empty-hot", "mid": "empty-hot"])!
        let emptyHotPage = try await api.comments(emptyHot, order: .hot, cursor: nil)
        XCTAssertTrue(emptyHotPage.items.isEmpty)
        XCTAssertNil(emptyHotPage.next)

        let emptyNoPeople = Post(["id": "empty-no-people", "mid": "empty-no-people"])!
        let emptyNoPeoplePage = try await api.comments(emptyNoPeople, order: .hot, cursor: nil)
        XCTAssertTrue(emptyNoPeoplePage.items.isEmpty)
        XCTAssertNil(emptyNoPeoplePage.next)

        let emptyWhitespace = Post(["id": "empty-space", "mid": "empty-space"])!
        let emptyWhitespacePage = try await api.comments(emptyWhitespace, order: .hot, cursor: nil)
        XCTAssertTrue(emptyWhitespacePage.items.isEmpty)
        XCTAssertNil(emptyWhitespacePage.next)

        let emptyTime = Post(["id": "empty-time", "mid": "empty-time"])!
        let emptyTimePage = try await api.comments(emptyTime, order: .time, cursor: nil)
        XCTAssertTrue(emptyTimePage.items.isEmpty)
        XCTAssertNil(emptyTimePage.next)

        let emptyChildRoot = Reply(["idstr": "empty-child", "user": ["id": "1"]])!
        let emptyChildPage = try await api.replies(to: emptyChildRoot, cursor: nil)
        XCTAssertTrue(emptyChildPage.items.isEmpty)
        XCTAssertNil(emptyChildPage.next)

        let emptyReposts = Post(["id": "empty-reposts", "mid": "empty-reposts"])!
        let emptyRepostsPage = try await api.reposts(of: emptyReposts, cursor: nil)
        XCTAssertTrue(emptyRepostsPage.items.isEmpty)
        XCTAssertNil(emptyRepostsPage.next)

        let firstPageFail = Post(["id": "first-fail", "mid": "first-fail"])!
        do {
            _ = try await api.comments(firstPageFail, order: .hot, cursor: nil)
            XCTFail("首屏明确失败时应抛出错误")
        } catch ServiceError.rejected(let message) {
            XCTAssertEqual(message, "评论加载失败，请稍后重试。")
        }

        let authFail = Post(["id": "auth-end", "mid": "auth-end"])!
        do {
            _ = try await api.comments(authFail, order: .hot, cursor: "600:0")
            XCTFail("鉴权失效时不应静默结束")
        } catch ServiceError.signIn {}

        let serverFail = Post(["id": "server-500", "mid": "server-500"])!
        do {
            _ = try await api.comments(serverFail, order: .hot, cursor: "600:0")
            XCTFail("服务端 500 时不应静默结束")
        } catch ServiceError.rejected(let message) {
            XCTAssertEqual(message, "微博返回 HTTP 500。")
        }
    }
}

private final class CommentPagingContract: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let query = Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        let sixComments: [JSONObject] = (1...6).map { ["idstr": "\($0)", "text": "评论\($0)", "user": ["id": "\($0)", "screen_name": "用户\($0)"]] }
        var status = 200
        let json: JSONObject
        switch (url.path, query["id"] ?? query["cid"] ?? "", query["max_id"] ?? query["page"] ?? "") {
        case ("/comments/hotflow", "single-six", ""):
            json = ["ok": 1, "data": ["data": sixComments, "max": 1, "max_id": 999999, "max_id_type": 0]]
        case ("/comments/hotflow", "total-six", ""):
            json = ["ok": 1, "data": ["data": sixComments, "total_number": 6, "max": 2, "max_id": 999999, "max_id_type": 0]]
        case ("/comments/hotflow", "silent-end", ""):
            json = ["ok": 1, "data": ["data": sixComments, "total_number": 10, "max": 2, "max_id": 600, "max_id_type": 0]]
        case ("/comments/hotflow", "silent-end", "600"):
            json = ["ok": 0]
        case ("/comments/hotflow", "msg-end", "600"):
            json = ["ok": 0, "msg": "没有更多评论"]
        case ("/comments/hotflow", "fetch-fail-end", "600"):
            json = ["ok": 0, "msg": "数据获取失败"]
        case ("/api/comments/show", "time-end", "2"):
            json = ["ok": 0]
        case ("/comments/hotFlowChild", "child-end", "100"):
            json = ["ok": 0]
        case ("/comments/hotflow", "empty-hot", ""):
            json = ["ok": 0, "msg": "数据获取失败"]
        case ("/comments/hotflow", "empty-no-people", ""):
            json = ["ok": 0, "msg": "还没有人评论"]
        case ("/comments/hotflow", "empty-space", ""):
            json = ["ok": 0, "msg": "   "]
        case ("/api/comments/show", "empty-time", "1"):
            json = ["ok": 0, "msg": "数据获取失败"]
        case ("/comments/hotFlowChild", "empty-child", "0"):
            json = ["ok": 0, "msg": "数据获取失败"]
        case ("/api/statuses/repostTimeline", "empty-reposts", "1"):
            json = ["ok": 0, "msg": "数据获取失败"]
        case ("/comments/hotflow", "first-fail", ""):
            json = ["ok": 0, "msg": "评论加载失败，请稍后重试。"]
        case ("/comments/hotflow", "auth-end", "600"):
            json = ["ok": -100]
        case ("/comments/hotflow", "server-500", "600"):
            status = 500
            json = ["ok": 0]
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class LoginRequestRecorder: WKWebView {
    var onRequest: ((URLRequest) -> Void)?
    override func load(_ request: URLRequest) -> WKNavigation? { onRequest?(request); return nil }
}

private final class InteractionContract: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "weibo.com", request.value(forHTTPHeaderField: "Referer") == "https://weibo.com/" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        let payload: String
        switch (url.path, url.query) {
        case ("/ajax/message/cmt", nil):
            payload = #"{"ok":1,"data":{"next_cursor":7000,"comments":[{"idstr":"7001","text":"新回复","user":{"id":2},"reply_comment":{"text":"原评论"},"status":{"idstr":"5000"}}]}}"#
        case ("/ajax/message/cmt", "max_id=7000"):
            payload = #"{"ok":0,"msg":"还没有收到评论"}"#
        case ("/ajax/statuses/mentions", nil):
            payload = #"{"ok":1,"data":{"statuses":[{"idstr":"5001","text":"微博中提到了你"}]}}"#
        case ("/ajax/comments/mentions", nil):
            payload = #"{"ok":1,"comments":[{"idstr":"7002","text_raw":"提到了你"}]}"#
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)); return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class OfflineContract: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
    override func stopLoading() {}
}

private final class LoginContract: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let verified = request.value(forHTTPHeaderField: "Cookie")?.contains("SUB=fixture-session") == true
        let account: JSONObject = ["uid": verified ? "42" : "0", "login": verified]
        let json: JSONObject = ["ok": 1, "data": account]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class WriteStub: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, path = url.path
        var json: JSONObject = ["ok": 1]
        if path == "/api/config" { json["data"] = ["uid": "42", "login": true, "st": "test-token"] }
        else {
            var data = request.httpBody ?? Data()
            if data.isEmpty, let stream = request.httpBodyStream {
                stream.open(); defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                while true { let count = stream.read(&buffer, maxLength: buffer.count); if count <= 0 { break }; data.append(buffer, count: count) }
            }
            let body = String(decoding: data, as: UTF8.self)
            let required: [String: [String]] = ["/api/attitudes/create": ["id=123", "attitude=heart"], "/api/comments/create": ["content=A%2BB%20%26%20C", "mid=456"], "/api/comments/reply": ["content=A%2BB%20%26%20C", "cid=789", "id=123", "mid=456"], "/comment/like": ["id=789"], "/comment/dislike": ["id=789"], "/api/statuses/repost": ["content=", "id=123"], "/api/statuses/update": ["pic_ids=photo-id"], "/api/statuses/uploadPic": ["name=\"pic\"", "image/jpeg"], "/api/friendships/destory": ["uid=42"]]
            if path == "/api/comments/reply" { json["data"] = ["id": "987", "text": "回复"] }
            if path.hasSuffix("uploadPic") { json["pic_id"] = "photo-id" }
            if request.httpMethod != "POST" || request.value(forHTTPHeaderField: "X-XSRF-TOKEN") != "test-token" || !body.contains("test-token") || required[path]?.allSatisfy(body.contains) != true { json = ["ok": 0, "msg": "写入请求与原接口不符：" + path] }
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!, protected = url.path == "/api/config"
        let response = HTTPURLResponse(url: url, statusCode: protected ? 432 : 200, httpVersion: nil, headerFields: nil)!
        let term = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "containerid" }?.value ?? ""
        var json: JSONObject = ["ok": 1, "data": ["cards": [["mblog": ["id": 1, "text": term]]]]]
        if url.path == "/feed/friends" || term == "102803" {
            let revalidates = request.cachePolicy == .reloadIgnoringLocalCacheData && request.value(forHTTPHeaderField: "Cache-Control") == "no-cache"
            let post: JSONObject = ["id": 1, "text": revalidates ? "revalidate" : "default"]
            json["data"] = ["statuses": [post], "cards": [["mblog": post]]] as JSONObject
        }
        if url.path == "/statuses/show" {
            let base = "https://fixture.invalid/\(UUID().uuidString)/"
            json["data"] = ["id": "123", "page_info": ["type": "video", "page_pic": base + "main.jpg"], "retweeted_status": ["page_info": ["type": "video", "page_pic": base + "quoted.jpg"]]] as JSONObject
        }
        if url.path == "/ajax/statuses/editHistory", url.host == "weibo.com", url.query == "mid=456&page=1", request.value(forHTTPHeaderField: "Referer") == "https://weibo.com/", request.value(forHTTPHeaderField: "Cookie") == "SUB=desktop" {
            json = ["ok": 1, "max_page": 1, "statuses": [["id": "456", "text": "新正文", "pic_ids": ["photo"]], ["id": "456", "history_type": 1, "text": "修改可见范围"]] as [JSONObject]]
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: json)); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
