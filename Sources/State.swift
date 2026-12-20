import SwiftUI
import WebKit
import CryptoKit

@Observable @MainActor
final class Pager<Item: Identifiable> {
    private(set) var items: [Item] = []
    private(set) var cursor: String?
    private(set) var loading = false
    private(set) var started = false
    private(set) var error: String?
    private(set) var authRequired = false
    private(set) var failedFirst = true
    @ObservationIgnored private var ids: Set<Item.ID> = []
    @ObservationIgnored private var visited: Set<String> = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loadingFirst = false
    @ObservationIgnored private var lastForegroundRefresh: ContinuousClock.Instant?
    typealias Fetch = (String?) async throws -> Page<Item>

    func refresh(foreground: Bool = false, restore: (() async -> Page<Item>?)? = nil, fetch: Fetch) async {
        guard !loadingFirst else { return }
        if foreground {
            let now = ContinuousClock.now
            if let lastForegroundRefresh, lastForegroundRefresh.duration(to: now) < .seconds(15) { return }
            lastForegroundRefresh = now
        }
        await load(first: true, restore: restore, fetch: fetch)
    }

    func load(first: Bool, restore: (() async -> Page<Item>?)? = nil, fetch: Fetch) async {
        guard first || (!loading && cursor != nil) else { return }
        generation += 1
        let stamp = generation, requested = first ? nil : cursor
        loading = true; loadingFirst = first; error = nil; authRequired = false
        defer { if stamp == generation { loading = false; loadingFirst = false } }
        do {
            if first, !started, items.isEmpty, let restore {
                let saved = await restore()
                try Task.checkCancellation()
                guard stamp == generation else { return }
                if let saved { items = saved.items.filter { ids.insert($0.id).inserted } }
            }
            let page = try await fetch(requested)
            try Task.checkCancellation()
            guard stamp == generation else { return }
            if first { ids.removeAll(); visited.removeAll(); items = [] }
            if let requested { visited.insert(requested) }
            let added = page.items.filter { ids.insert($0.id).inserted }
            items.append(contentsOf: added)
            cursor = page.next.flatMap { visited.contains($0) || (!page.items.isEmpty && added.isEmpty) ? nil : $0 }
            started = true
        } catch {
            guard stamp == generation, !Task.isCancelled, (error as? URLError)?.code != .cancelled else { return }
            self.error = error.localizedDescription; failedFirst = first; started = true
            if case ServiceError.signIn = error { authRequired = true }
        }
    }
}

struct Library: Codable {
    var saved: [Post] = [], history: [Post] = [], draft = ""
    var readLater: [ReadingEntry] = []
    var timelineFilters = TimelineFilters()

    init(draft: String = "") { self.draft = draft }
    init(from decoder: Decoder) throws {
        let data = try decoder.container(keyedBy: CodingKeys.self)
        saved = try data.decode([Post].self, forKey: .saved); history = try data.decode([Post].self, forKey: .history)
        draft = try data.decode(String.self, forKey: .draft)
        readLater = try data.decodeIfPresent([ReadingEntry].self, forKey: .readLater) ?? []
        timelineFilters = try data.decodeIfPresent(TimelineFilters.self, forKey: .timelineFilters) ?? TimelineFilters()
    }
}

struct TimelinePosition: Codable, Equatable {
    let channel: String, post: Post
    var feed: Feed? {
        switch channel {
        case "recommended": .recommended
        case "following": .following
        default: nil
        }
    }
}

struct TimelineFilters: Codable {
    var posts: [String: String] = [:], authors: [String: String] = [:]
    var keywords: [String] = []

    var isEmpty: Bool { posts.isEmpty && authors.isEmpty && keywords.isEmpty }

    func allows(_ post: Post) -> Bool {
        guard posts[post.id] == nil, authors[post.body.author.id] == nil else { return false }
        if let quote = post.quote, authors[quote.author.id] != nil { return false }
        return !keywords.contains { keyword in
            post.body.text.localizedCaseInsensitiveContains(keyword) || post.quote?.text.localizedCaseInsensitiveContains(keyword) == true
        }
    }

    mutating func addKeyword(_ input: String) {
        let keyword = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, !keywords.contains(where: { $0.localizedCaseInsensitiveCompare(keyword) == .orderedSame }) else { return }
        keywords.append(keyword)
    }
}

struct ReadingEntry: Codable, Identifiable {
    var id: String { post.id }
    let post: Post
    var read = false
    func matches(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || [post.body.text, post.body.author.name, post.quote?.text, post.quote?.author.name].compactMap { $0 }.contains { $0.localizedCaseInsensitiveContains(term) }
    }
}

actor LibraryDisk {
    private var revisions: [String: Int] = [:]
    private let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "CoboLibrary")) { self.folder = folder }

    private func file(_ scope: String) -> URL { folder.appendingPathComponent(Data(scope.utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_") + ".json") }

    func read(_ scope: String) -> Library {
        (try? JSONDecoder().decode(Library.self, from: Data(contentsOf: file(scope)))) ?? Library()
    }

    func store(_ library: Library, scope: String, revision: Int) throws {
        guard revision > revisions[scope, default: -1] else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(library).write(to: file(scope), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        revisions[scope] = revision
    }
}

@MainActor @Observable
final class Client {
    private(set) var api: WeiboAPI
    private(set) var uid: String?
    private(set) var library = Library()
    private(set) var identity = UUID()
    private(set) var ready = false
    var changedPosts: [String: Post] = [:]
    private(set) var commentLikes: [String: (liked: Bool, count: Int)] = [:]
    private(set) var pendingLikes: Set<String> = []
    private(set) var threadCounts: [String: Int] = [:]
    var loginSheet = false
    var storageError: String?
    let webStore: WKWebsiteDataStore
    private let makeAPI: () -> WeiboAPI
    private let disk: LibraryDisk
    private let snapshots: FeedCache
    private let defaults: UserDefaults
    private static let receiptKey = "verifiedMobileSession"
    private var revision = 0
    @ObservationIgnored private var pendingTimelinePosition: (key: String, position: TimelinePosition)?
    @ObservationIgnored private var timelinePositionWriter: Task<Void, Never>?
    var signedIn: Bool { uid != nil }

    init(webStore: WKWebsiteDataStore? = nil, defaults: UserDefaults = .standard, disk: LibraryDisk = LibraryDisk(), snapshots: FeedCache = FeedCache(), makeAPI: @escaping () -> WeiboAPI = { WeiboAPI() }) {
        self.webStore = webStore ?? .default(); self.defaults = defaults; self.disk = disk; self.snapshots = snapshots
        self.makeAPI = makeAPI; api = makeAPI()
    }

    static func sessionFingerprint(_ cookies: [HTTPCookie]) -> String? {
        let valid = cookies.filter {
            $0.name == "SUB" && !$0.value.isEmpty && WeiboAPI.isMobileCookie($0) &&
                ($0.expiresDate ?? .distantFuture) > Date() && ["/", "/api", "/api/", "/api/config"].contains($0.path)
        }
        guard !valid.isEmpty else { return nil }
        let material = valid.map { [$0.domain, $0.path, $0.value].joined(separator: "\n") }.sorted().joined(separator: "\u{0}")
        return SHA256.hash(data: Data(material.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func start() async {
        guard !ready else { return }
        let cookies = await webStore.httpCookieStore.allCookies()
        if let fingerprint = Self.sessionFingerprint(cookies) {
            await api.install(cookies)
            do {
                let account = try await api.account(); uid = account.uid
                defaults.set(["uid": account.uid, "fingerprint": fingerprint], forKey: Self.receiptKey)
            } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(error.code) {
                let receipt = defaults.dictionary(forKey: Self.receiptKey) as? [String: String]
                uid = receipt?["fingerprint"] == fingerprint ? receipt?["uid"] : nil
            } catch { defaults.removeObject(forKey: Self.receiptKey) }
            if uid == nil { await api.stop(); api = makeAPI() }
        } else {
            defaults.removeObject(forKey: Self.receiptKey)
        }
        library = await disk.read(uid ?? "guest"); ready = true
    }

    func confirmLogin() async throws {
        let cookies = await webStore.httpCookieStore.allCookies()
        guard let fingerprint = Self.sessionFingerprint(cookies) else { throw ServiceError.rejected("尚未收到移动微博的登录会话。请先在官方页面完成登录和验证，再点「检查登录」。") }
        let next = makeAPI()
        do {
            await next.install(cookies)
            let id = try await next.account().uid
            try Task.checkCancellation()
            guard Self.sessionFingerprint(await webStore.httpCookieStore.allCookies()) == fingerprint else { throw ServiceError.rejected("登录会话已变化，请重新检查。") }
            try Task.checkCancellation()
            defaults.set(["uid": id, "fingerprint": fingerprint], forKey: Self.receiptKey)
            await replace(api: next, uid: id); loginSheet = false
        } catch { await next.stop(); throw error }
    }

    func signOut() async {
        ready = false
        defaults.removeObject(forKey: Self.receiptKey)
        await webStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        await replace(api: makeAPI(), uid: nil)
    }

    private func replace(api newAPI: WeiboAPI, uid newUID: String?) async {
        let old = api
        ready = false; await old.stop()
        library = await disk.read(newUID ?? "guest")
        changedPosts = [:]; commentLikes = [:]; pendingLikes = []; threadCounts = [:]
        uid = newUID; api = newAPI; identity = UUID(); ready = true
    }

    func bookmark(_ post: Post) {
        if library.saved.contains(where: { $0.id == post.id }) { library.saved.removeAll { $0.id == post.id } }
        else { library.saved.insert(post, at: 0) }
        persist()
    }

    func opened(_ post: Post) {
        library.history.removeAll { $0.id == post.id }; library.history.insert(post, at: 0)
        library.history = Array(library.history.prefix(150)); persist()
    }

    func clearHistory() { library.history = []; persist() }
    func saveDraft(_ text: String) { library.draft = text; persist() }

    private var timelinePositionKey: String { "timeline.position." + (uid ?? "guest") }

    func lastTimelinePosition() -> TimelinePosition? {
        let key = timelinePositionKey
        if let pending = pendingTimelinePosition, pending.key == key { return pending.position }
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(TimelinePosition.self, from: data)
    }

    func rememberTimelinePosition(_ post: Post, in feed: Feed) {
        guard ready, let channel = feed.cacheKey else { return }
        let key = timelinePositionKey
        let position = TimelinePosition(channel: channel, post: post)
        pendingTimelinePosition = (key, position)
        timelinePositionWriter?.cancel()
        timelinePositionWriter = Task { [weak self] in
            let data = await Task.detached(priority: .utility) {
                try? JSONEncoder().encode(position)
            }.value
            guard !Task.isCancelled, let self, let data else { return }
            self.defaults.set(data, forKey: key)
        }
    }

    func updateTimelineFilters(_ update: (inout TimelineFilters) -> Void) {
        update(&library.timelineFilters)
        persist()
    }

    func toggleReading(_ post: Post) {
        if library.readLater.contains(where: { $0.id == post.id }) { library.readLater.removeAll { $0.id == post.id } }
        else { library.readLater.insert(ReadingEntry(post: post), at: 0) }
        persist()
    }

    func setRead(_ id: String, to read: Bool) {
        guard let index = library.readLater.firstIndex(where: { $0.id == id }), library.readLater[index].read != read else { return }
        library.readLater[index].read = read; persist()
    }

    func replied(to root: Reply, post: Post) {
        threadCounts[root.id] = max(root.replyCount, threadCounts[root.id] ?? 0) + 1
        var updated = changedPosts[post.id] ?? post; updated.comments += 1; changedPosts[post.id] = updated
    }

    func likeComment(_ comment: Reply) async throws {
        guard signedIn else { loginSheet = true; return }
        guard pendingLikes.insert(comment.id).inserted else { return }
        let scope = identity; var current = comment
        if let reaction = commentLikes[comment.id] { current.liked = reaction.liked; current.likes = reaction.count }
        defer { if scope == identity { pendingLikes.remove(comment.id) } }
        try await api.like(current)
        if scope == identity { commentLikes[comment.id] = (!current.liked, max(0, current.likes + (current.liked ? -1 : 1))) }
    }

    func cachedFeed(_ feed: Feed) async -> Page<Post>? {
        guard let key = feed.cacheKey else { return nil }
        return await snapshots.read(scope: uid ?? "guest", key: key)
    }

    func timeline(_ feed: Feed, cursor: String?) async throws -> Page<Post> {
        let scope = uid ?? "guest"
        let page = try await api.feed(feed, cursor: cursor)
        try Task.checkCancellation()
        if cursor == nil, let key = feed.cacheKey { await snapshots.store(page, scope: scope, key: key) }
        return page
    }

    private func persist() {
        revision += 1
        let scope = uid ?? "guest", value = library, version = revision
        Task {
            do { try await disk.store(value, scope: scope, revision: version) }
            catch { storageError = "本机存储写入失败：" + error.localizedDescription }
        }
    }
}

extension Feed {
    var cacheKey: String? {
        switch self {
        case .recommended: "recommended"
        case .following: "following"
        default: nil
        }
    }
}

actor FeedCache {
    private struct Snapshot: Codable { let date: Date, posts: [Post], cursor: String? }
    private let folder: URL
    init(folder: URL = URL.cachesDirectory.appending(path: "CoboFeeds")) { self.folder = folder }

    private func file(_ scope: String, _ key: String) -> URL {
        folder.appendingPathComponent(Data((scope + ":" + key).utf8).base64EncodedString().replacingOccurrences(of: "/", with: "_") + ".json")
    }

    func store(_ page: Page<Post>, scope: String, key: String, date: Date = .now) {
        guard page.items.count <= 100 else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Snapshot(date: date, posts: page.items, cursor: page.next))
            try data.write(to: file(scope, key), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { return }
    }

    func read(scope: String, key: String) -> Page<Post>? {
        guard let bytes = try? Data(contentsOf: file(scope, key)), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: bytes),
              Date().timeIntervalSince(snapshot.date) < 86_400, !snapshot.posts.isEmpty else { return nil }
        return Page(items: snapshot.posts, next: snapshot.cursor)
    }
}
