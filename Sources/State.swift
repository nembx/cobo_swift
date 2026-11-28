import SwiftUI
import WebKit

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
    typealias Fetch = (String?) async throws -> Page<Item>

    func load(first: Bool, fetch: Fetch) async {
        guard first || (!loading && cursor != nil) else { return }
        generation += 1
        let stamp = generation, requested = first ? nil : cursor
        loading = true; error = nil; authRequired = false
        defer { if stamp == generation { loading = false } }
        do {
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
    var loginSheet = false
    var storageError: String?
    private let disk = LibraryDisk()
    private let snapshots = FeedCache()
    private var revision = 0
    var demo: Bool { api.demo }
    var signedIn: Bool { uid != nil }

    init() { api = WeiboAPI(demo: ProcessInfo.processInfo.arguments.contains("-sample-feed")) }

    func start() async {
        guard !ready else { return }
        if !demo {
            let cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            await api.install(cookies)
            if cookies.contains(where: { $0.name == "SUB" }) {
                do { uid = try await api.account().uid }
                catch { await api.stop(); api = WeiboAPI() }
            }
            library = await disk.read(uid ?? "guest")
        }
        ready = true
    }

    func confirmLogin() async throws {
        let next = WeiboAPI()
        await next.install(WKWebsiteDataStore.default().httpCookieStore.allCookies())
        let id = try await next.account().uid
        await replace(api: next, uid: id); loginSheet = false
    }

    func toggleDemo() async {
        ready = false
        if demo { await replace(api: WeiboAPI(), uid: nil); ready = false; await start() }
        else { await replace(api: WeiboAPI(demo: true), uid: nil) }
    }

    func signOut() async {
        ready = false
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        await replace(api: WeiboAPI(), uid: nil)
    }

    private func replace(api newAPI: WeiboAPI, uid newUID: String?) async {
        let old = api
        ready = false; await old.stop()
        library = newAPI.demo ? Library() : await disk.read(newUID ?? "guest")
        changedPosts = [:]; uid = newUID; api = newAPI; identity = UUID(); ready = true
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

    func cachedFeed(_ feed: Feed) async -> Page<Post>? {
        guard !demo, let key = feed.cacheKey else { return nil }
        return await snapshots.read(scope: uid ?? "guest", key: key)
    }

    func timeline(_ feed: Feed, cursor: String?) async throws -> Page<Post> {
        let scope = uid ?? "guest", live = !demo
        let page = try await api.feed(feed, cursor: cursor)
        try Task.checkCancellation()
        if live, cursor == nil, let key = feed.cacheKey { await snapshots.store(page, scope: scope, key: key) }
        return page
    }

    private func persist() {
        guard !demo else { return }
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
        case .circle: "circle"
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

enum Samples {
    private static let subjects = ["城市漫步", "摄影", "周末"]
    static func feed(_ feed: Feed, cursor: String?) -> Page<Post> {
        let offset = Int(cursor ?? "0") ?? 0, limit = 168
        guard offset < limit else { return Page(items: [], next: nil) }
        let image = Bundle.main.url(forResource: "favicon", withExtension: "png")
        let items = (offset..<min(offset + 24, limit)).compactMap { index -> Post? in
            let subject = subjects[index % subjects.count]
            let author: JSONObject = ["id": String(10 + index % 3), "screen_name": ["慢步手记", "光影收藏家", "周末编辑室"][index % 3]]
            if case .user(let selected) = feed, selected.id != author.string("id") { return nil }
            let text = "#\(subject)# 离线样本 \(index + 1) · 记录沿途遇见的人和风景。" + String(repeating: "\n从街角出发，看看今天有什么新发现。", count: index % 4)
            if case .search(let term) = feed, !text.localizedCaseInsensitiveContains(term) { return nil }
            var json: JSONObject = ["id": String(1000 + index), "user": author, "text": text, "source": "COBO 示例", "created_at": "今天", "comments_count": 1, "attitudes_count": index % 17]
            if index % 3 == 1 { json["retweeted_status"] = ["user": ["screen_name": "原作者"], "text": "这是一条转发内容。"] }
            guard var post = Post(json) else { return nil }
            if let image, index % 2 == 0 { post.body.pictures = Array(repeating: Picture(thumbnail: image, original: image, live: nil), count: [1, 4, 9][(index / 2) % 3]) }
            return post
        }
        return Page(items: items, next: offset + 24 < limit && !items.isEmpty ? String(offset + 24) : nil)
    }
}
