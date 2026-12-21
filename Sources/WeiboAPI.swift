import Foundation

enum ServiceError: LocalizedError {
    case signIn, invalid, rejected(String)
    var errorDescription: String? {
        switch self {
        case .signIn: "微博需要登录或重新验证，请到「我」使用官方网页登录。"
        case .invalid: "未收到预期的微博数据，请稍后重试。"
        case .rejected(let reason): reason
        }
    }
}

private final class APIRedirects: NSObject, URLSessionTaskDelegate {
    let cookies: HTTPCookieStorage?
    init(_ cookies: HTTPCookieStorage?) { self.cookies = cookies }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, ["m.weibo.cn", "weibo.com"].contains(url.host), url.host == task.originalRequest?.url?.host,
              url.scheme == "https", url.port == nil || url.port == 443 else { completionHandler(nil); return }
        var redirected = request
        redirected.setValue(HTTPCookie.requestHeaderFields(with: cookies?.cookies(for: url) ?? [])["Cookie"], forHTTPHeaderField: "Cookie")
        completionHandler(redirected)
    }
}

enum Writing: Hashable {
    case publish, comment(Post), reply(Post, Reply), repost(Post), message(Conversation)

    var title: String {
        switch self {
        case .publish: "写微博"
        case .comment: "写评论"
        case .reply(_, let target): "回复 @" + target.author.name
        case .repost: "转发微博"
        case .message: "发私信"
        }
    }
}

struct Conversation: Identifiable, Hashable {
    let id: String, name: String, excerpt: String, recipient: String, isGroup: Bool
    let avatar: URL?

    init?(_ json: JSONObject) {
        let author = Author(json.object("user"))
        let params = URLComponents(string: json.string("scheme"))?.queryItems ?? []
        let group = params.first { $0.name == "gid" }?.value?.nonempty
        guard let target = group ?? params.first(where: { $0.name == "uid" })?.value?.nonempty ?? author.id.nonempty else { return nil }
        recipient = target; isGroup = group != nil; id = (isGroup ? "group-" : "user-") + target
        avatar = isGroup ? json.string("group_avatar").mediaURL ?? json.string("avatar").mediaURL : author.avatar ?? json.string("avatar").mediaURL
        name = (isGroup ? json.string("group_name").nonempty : nil) ?? author.name; excerpt = Markup.text(json.string("text"))
    }
}

struct ChatEntry: Identifiable {
    let id: String, sender: String, text: String, date: String
    let senderName: String?, senderAvatar: URL?
    init?(_ json: JSONObject, users: JSONObject = [:]) {
        guard let identifier = json.string("id").nonempty else { return nil }
        let user = json["from_user"] as? JSONObject ?? json.object("sender"), author = Author(user)
        let senderID = json.string("sender_id").nonempty ?? author.id
        id = identifier; sender = senderID
        let directory = users.object(senderID), listed = Author(directory)
        let embeddedMatches = author.id.isEmpty || author.id == senderID, listedMatches = listed.id.isEmpty || listed.id == senderID
        senderName = (embeddedMatches ? user.string("screen_name").nonempty : nil) ?? (listedMatches ? directory.string("screen_name").nonempty : nil)
        senderAvatar = (embeddedMatches ? author.avatar : nil) ?? (listedMatches ? listed.avatar : nil)
        text = Markup.text(json.string("text")).nonempty ?? "[附件]"; date = json.string("created_at")
    }

    func avatar(in conversation: Conversation) -> URL? {
        senderAvatar ?? (!conversation.isGroup && sender == conversation.recipient ? conversation.avatar : nil)
    }
}

enum CommentOrder: String, CaseIterable { case hot = "热门", time = "最新" }

enum InteractionKind: String, CaseIterable {
    case comments = "评论与回复"
    case postMentions = "@微博"
    case commentMentions = "@评论"

    var path: String {
        switch self {
        case .comments: "ajax/message/cmt"
        case .postMentions: "ajax/statuses/mentions"
        case .commentMentions: "ajax/comments/mentions"
        }
    }
}

struct Interaction: Identifiable {
    let id: String, author: Author, date: WeiboTime
    let action: String, text: String, runs: [Markup.Run]?
    let replyText: String?, post: Post?

    init?(_ json: JSONObject, kind: InteractionKind) {
        guard let id = json.string("idstr").nonempty ?? json.string("id").nonempty else { return nil }
        self.id = id
        author = Author(json.object("user"))
        date = WeiboTime(json.string("created_at"))
        if kind == .postMentions {
            guard let status = Post(json) else { return nil }
            post = status
            text = status.body.text
            runs = status.body.runs
            action = "在微博中提到了你"
            replyText = nil
        } else {
            let html = json.string("text").nonempty ?? json.string("text_raw")
            text = Markup.text(html)
            runs = Markup.runs(html)
            let reply = (json["reply_comment"] as? JSONObject) ?? (json["reply"] as? JSONObject)
            replyText = reply.flatMap { Markup.text($0.string("text").nonempty ?? $0.string("text_raw")).nonempty }
            post = Post(json.object("status")) ?? reply.flatMap { Post($0.object("status")) }
            if kind == .commentMentions { action = "在评论中提到了你" }
            else { action = reply == nil ? "评论了你的微博" : "回复了你的评论" }
        }
    }
}

actor WeiboAPI {
    private let session: URLSession
    private let cookieStore: HTTPCookieStorage?
    private static let base = URL(string: "https://m.weibo.cn")!
    private struct StatusMedia {
        let original: VideoMedia?, quote: VideoMedia?, expires: Date
    }
    private var mediaCache: [String: StatusMedia] = [:]
    private var statusRequests: [String: Task<JSONObject, Error>] = [:]

    init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 18
        configuration.urlCache = nil
        cookieStore = configuration.httpCookieStorage
        session = URLSession(configuration: configuration, delegate: APIRedirects(cookieStore), delegateQueue: nil)
    }

    nonisolated static func isMobileCookie(_ cookie: HTTPCookie) -> Bool {
        ["m.weibo.cn", ".m.weibo.cn", ".weibo.cn"].contains(cookie.domain.lowercased())
    }

    func install(_ cookies: [HTTPCookie]) {
        for cookie in cookies where (Self.isMobileCookie(cookie) || ["weibo.com", ".weibo.com"].contains(cookie.domain.lowercased())) && (cookie.expiresDate ?? .distantFuture) > Date() { cookieStore?.setCookie(cookie) }
    }

    func stop() { statusRequests.values.forEach { $0.cancel() }; session.invalidateAndCancel() }

    static func form(_ fields: [String: String]) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return fields.sorted { $0.key < $1.key }.map { key, value in
            (key.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
    }

    private static func isNoContentMessage(_ reason: String) -> Bool {
        guard !reason.contains("登录"), !reason.contains("验证") else { return false }
        return [
            "还没有内容", "还没有收到", "还没有评论", "还没有转发", "还没有回复",
            "还没有人", "暂无", "没有更多", "已无更多",
            "没有内容", "没有数据", "没有评论", "没有转发", "没有回复",
            "内容为空", "数据为空", "评论为空", "列表为空"
        ].contains { reason.contains($0) }
    }

    private func request(_ path: String, query: [String: String] = [:], token: String? = nil, body: Data? = nil, contentType: String? = nil, desktop: Bool = false, revalidate: Bool = false, allowSilentEmpty: Bool = false) async throws -> JSONObject {
        let base = desktop ? URL(string: "https://weibo.com")! : Self.base
        var parts = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.percentEncodedQuery = Self.form(query) }
        let url = parts.url!
        var request = URLRequest(url: url)
        if revalidate {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        }
        if let cookies = cookieStore?.cookies(for: url), !cookies.isEmpty {
            request.setValue(HTTPCookie.requestHeaderFields(with: cookies)["Cookie"], forHTTPHeaderField: "Cookie")
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(base.absoluteString + "/", forHTTPHeaderField: "Referer")
        request.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        if desktop {
            request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        } else { request.setValue("1", forHTTPHeaderField: "MWeibo-Pwa") }
        if let body {
            request.httpMethod = "POST"; request.httpBody = body
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            request.setValue(token, forHTTPHeaderField: "X-XSRF-TOKEN")
            request.setValue("https://m.weibo.cn", forHTTPHeaderField: "Origin")
        }
        let (bytes, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw ServiceError.invalid }
        if [301, 302, 303, 307, 308, 401, 403, 432].contains(http.statusCode) { throw ServiceError.signIn }
        guard (200..<300).contains(http.statusCode) else { throw ServiceError.rejected("微博返回 HTTP \(http.statusCode)。") }
        guard let json = try? JSONSerialization.jsonObject(with: bytes) as? JSONObject else { throw ServiceError.invalid }
        if json.string("ok") == "-100" { throw ServiceError.signIn }
        if let ok = json["ok"], String(describing: ok) != "1" {
            let rawReason = json.string("msg").trimmingCharacters(in: .whitespacesAndNewlines).nonempty
                ?? json.string("message").trimmingCharacters(in: .whitespacesAndNewlines).nonempty
            if body == nil {
                if let rawReason, Self.isNoContentMessage(rawReason) {
                    return desktop ? ["statuses": [JSONObject]()] : ["data": JSONObject()]
                }
                if rawReason == nil && allowSilentEmpty {
                    return desktop ? ["statuses": [JSONObject]()] : ["data": JSONObject()]
                }
            }
            throw ServiceError.rejected(rawReason ?? "微博拒绝了这次请求。")
        }
        return json
    }

    func account() async throws -> (uid: String, token: String) {
        let data = try await request("api/config").object("data")
        guard let uid = data.string("uid").cursor, uid.allSatisfy(\.isNumber), ["", "true", "1"].contains(data.string("login").lowercased()) else { throw ServiceError.signIn }
        return (uid, data.string("st"))
    }

    func feed(_ feed: Feed, cursor: String?) async throws -> Page<Post> {
        let path: String, query: [String: String]
        switch feed {
        case .following:
            path = "feed/friends"; query = cursor.map { ["max_id": $0] } ?? [:]
        case .recommended, .search, .user:
            path = "api/container/getIndex"
            var parameters: [String: String] = [:]
            switch feed {
            case .search(let term): parameters = ["containerid": "100103type=1&q=\(term)", "page_type": "searchall", "page": cursor ?? "1"]
            case .user(let author): parameters["containerid"] = "107603" + author.id
            default: parameters["containerid"] = "102803"
            }
            if case .search = feed {} else { parameters["since_id"] = cursor }
            query = parameters
        }
        let data = try await request(path, query: query, revalidate: cursor == nil && feed.cacheKey != nil).object("data")
        if data["statuses"] as? Bool == false { throw ServiceError.signIn }
        return FeedParser.parse(data, feed: feed, cursor: cursor)
    }

    func trends() async throws -> [String] {
        let data = try await request("api/container/getIndex", query: ["containerid": "106003type=25&t=3&disable_hot=1&filter_type=realtimehot"]).object("data")
        var seen: Set<String> = []
        return data.objects("cards").flatMap { $0.objects("card_group") }.compactMap { item in
            guard !item.string("itemid").contains("is_ad_pos"), let title = item.string("desc").nonempty ?? item.string("title_sub").nonempty, seen.insert(title).inserted else { return nil }
            return title
        }
    }

    func profile(_ author: Author) async throws -> ProfileInfo {
        let info = try await request("api/container/getIndex", query: ["type": "uid", "value": author.id]).object("data").object("userInfo")
        guard let profile = ProfileInfo(info, for: author.id) else { throw ServiceError.invalid }
        return profile
    }

    func follow(_ uid: String, enabled: Bool) async throws {
        try await write(enabled ? "api/friendships/create" : "api/friendships/destory", ["uid": uid], token: account().token)
    }

    func people(_ source: PeopleSource, ownUID: String?, cursor: String?) async throws -> Page<Author> {
        let number = Int(cursor ?? "1") ?? 1
        var query: [String: String]
        switch source {
        case .search(let term): query = ["containerid": "100103type=3&q=" + term, "page_type": "searchall", "page": String(number)]
        case .relations(let uid, let followers):
            let cid = followers ? (uid == ownUID ? "231016_-_selffans" : "231051_-_fans_-_" + uid) : (uid == ownUID ? "231093_-_selffollowed" : "231051_-_followers_-_" + uid)
            query = ["containerid": cid, followers ? "since_id" : "page": String(followers ? (number - 1) * 20 : number)]
        }
        let cards = try await request("api/container/getIndex", query: query).object("data").objects("cards")
        var authors: [Author] = []
        func collect(_ card: JSONObject) {
            if let user = card["user"] as? JSONObject { let author = Author(user); if !author.id.isEmpty { authors.append(author) } }
            card.objects("card_group").forEach(collect)
        }
        for card in cards {
            if case .relations = source, card.int("card_type") != 11 || (card["card_style"] != nil && !(card["card_style"] is NSNull)) { continue }
            collect(card)
        }
        return Page(items: authors, next: authors.isEmpty ? nil : String(number + 1))
    }

    private func statusData(id: String) async throws -> JSONObject {
        if let pending = statusRequests[id] { return try await pending.value }
        let task = Task {
            let data = try await request("statuses/show", query: ["id": id]).object("data")
            guard (data.string("idstr").nonempty ?? data.string("id")) == id else { throw ServiceError.invalid }
            return data
        }
        statusRequests[id] = task
        defer { statusRequests[id] = nil }
        return try await task.value
    }

    private func rememberMedia(_ post: Post) {
        mediaCache[post.id] = StatusMedia(original: post.body.videoMedia, quote: post.quote?.videoMedia, expires: .now.addingTimeInterval(300))
        if mediaCache.count > 128, let oldest = mediaCache.min(by: { $0.value.expires < $1.value.expires }) { mediaCache[oldest.key] = nil }
    }

    func videoMedia(for id: String, quoted: Bool) async throws -> VideoMedia? {
        if let cached = mediaCache[id], cached.expires > .now { return quoted ? cached.quote : cached.original }
        let data = try await statusData(id: id)
        guard let post = Post(data) else { throw ServiceError.invalid }
        rememberMedia(post)
        return quoted ? post.quote?.videoMedia : post.body.videoMedia
    }

    func detail(_ post: Post) async throws -> Post {
        var data = try await statusData(id: post.id)
        if data.int("isLongText") == 1, data.object("longText").string("longTextContent").isEmpty,
           let extended = try? await request("statuses/extend", query: ["id": post.id]).object("data").string("longTextContent").nonempty { data["longTextContent"] = extended }
        guard let fresh = Post(data) else { throw ServiceError.invalid }; rememberMedia(fresh); return fresh
    }

    private static func isEmptyCommentsError(_ reason: String) -> Bool {
        guard !reason.hasPrefix("微博返回 HTTP "), !reason.contains("登录"), !reason.contains("验证") else { return false }
        return isNoContentMessage(reason) || reason.contains("数据获取失败") || reason.contains("不存在")
    }

    private static func reachedEndOnFirstPage(_ json: JSONObject, itemCount: Int) -> Bool {
        if json["max"] != nil, json.int("max") <= 1 { return true }
        if json["total_number"] != nil {
            let total = json.int("total_number")
            if total <= 0 || itemCount >= total { return true }
        }
        return false
    }

    func comments(_ post: Post, order: CommentOrder, cursor: String?) async throws -> Page<Reply> {
        var params = ["id": post.id], path = "api/comments/show"
        if order == .hot {
            path = "comments/hotflow"; params["mid"] = post.mid
            let parts = cursor?.components(separatedBy: ":") ?? []
            params["max_id"] = parts.first; params["max_id_type"] = parts.last ?? "0"
        } else { params["page"] = cursor ?? "1" }
        let data: JSONObject
        do {
            data = try await request(path, query: params, allowSilentEmpty: true).object("data")
        } catch ServiceError.rejected(let reason) where Self.isEmptyCommentsError(reason) {
            return Page(items: [], next: nil)
        }
        let items = data.objects("data").compactMap(Reply.init), page = Int(cursor ?? "1") ?? 1
        guard !items.isEmpty else { return Page(items: [], next: nil) }
        if cursor == nil, Self.reachedEndOnFirstPage(data, itemCount: items.count) {
            return Page(items: items, next: nil)
        }
        let next = order == .hot ? Self.hotCursor(data) : (page < data.int("max") ? String(page + 1) : nil)
        return Page(items: items, next: next != cursor ? next : nil)
    }

    func editHistory(mid: String, cursor: String?) async throws -> Page<EditVersion> {
        let page = Int(cursor ?? "1") ?? 1
        let json = try await request("ajax/statuses/editHistory", query: ["mid": mid, "page": String(page)], desktop: true)
        guard let statuses = json["statuses"] as? [JSONObject] else { throw ServiceError.invalid }
        let versions = statuses.compactMap(EditVersion.init)
        let more = !versions.isEmpty && (json["max_page"] == nil || page < json.int("max_page"))
        return Page(items: versions, next: more ? String(page + 1) : nil)
    }

    private static func hotCursor(_ json: JSONObject) -> String? {
        guard let raw = json.string("max_id").cursor else { return nil }
        if let numeric = Int64(raw), numeric <= 0 { return nil }
        return raw + ":" + (json.string("max_id_type").nonempty ?? "0")
    }

    func replies(to root: Reply, cursor: String?) async throws -> Page<Reply> {
        let parts = cursor?.components(separatedBy: ":") ?? []
        let json: JSONObject
        do {
            json = try await request("comments/hotFlowChild", query: ["cid": root.id, "max_id": parts.first ?? "0", "max_id_type": parts.last ?? "0"], allowSilentEmpty: true)
        } catch ServiceError.rejected(let reason) where Self.isEmptyCommentsError(reason) {
            return Page(items: [], next: nil)
        }
        let items = json.objects("data").compactMap(Reply.init)
        guard !items.isEmpty else { return Page(items: [], next: nil) }
        if cursor == nil, Self.reachedEndOnFirstPage(json, itemCount: items.count) {
            return Page(items: items, next: nil)
        }
        let next = Self.hotCursor(json)
        return Page(items: items, next: next == cursor ? nil : next)
    }

    func reposts(of post: Post, cursor: String?) async throws -> Page<Post> {
        let page = Int(cursor ?? "1") ?? 1
        let data: JSONObject
        do {
            data = try await request("api/statuses/repostTimeline", query: ["id": post.id, "page": String(page)], allowSilentEmpty: true).object("data")
        } catch ServiceError.rejected(let reason) where Self.isEmptyCommentsError(reason) {
            return Page(items: [], next: nil)
        }
        let items = data.objects("data").compactMap(Post.init)
        guard !items.isEmpty else { return Page(items: [], next: nil) }
        if cursor == nil, Self.reachedEndOnFirstPage(data, itemCount: items.count) {
            return Page(items: items, next: nil)
        }
        return Page(items: items, next: page < data.int("max") ? String(page + 1) : nil)
    }

    func inbox(_ cursor: String?) async throws -> Page<Conversation> {
        let number = Int(cursor ?? "1") ?? 1
        let values = try await request("message/msglist", query: ["page": String(number)]).objects("data").compactMap(Conversation.init)
        return Page(items: values, next: values.isEmpty ? nil : String(number + 1))
    }

    func interactions(_ kind: InteractionKind, cursor: String?) async throws -> Page<Interaction> {
        let query = cursor.map { ["max_id": $0] } ?? [:]
        let response: JSONObject
        do {
            response = try await request(kind.path, query: query, desktop: true)
        } catch ServiceError.rejected(let reason) where reason.contains("还没有") {
            return Page(items: [], next: nil)
        }
        let data = response["data"] as? JSONObject ?? response
        let listKey = kind == .postMentions ? "statuses" : "comments"
        let items = data.objects(listKey).compactMap { Interaction($0, kind: kind) }
        let next = data.string("next_cursor").nonempty ?? data.string("max_id")
        return Page(items: items, next: !items.isEmpty && next != cursor ? next.cursor : nil)
    }

    func chat(_ conversation: Conversation, cursor: String?) async throws -> Page<ChatEntry> {
        var query = [conversation.isGroup ? "gid" : "uid": conversation.recipient, "count": "20"]
        query["max_id"] = cursor
        let data = try await request(conversation.isGroup ? "api/groupchat/list" : "api/chat/list", query: query).object("data")
        let users = data.object("users")
        var entries = data.objects("msgs").compactMap { ChatEntry($0, users: users) }; if conversation.isGroup { entries.reverse() }
        let next = entries.count < 20 ? nil : entries.last?.id
        return Page(items: entries, next: next == cursor ? nil : next)
    }

    @discardableResult private func write(_ path: String, _ fields: [String: String], token: String) async throws -> JSONObject {
        guard !token.isEmpty else { throw ServiceError.signIn }
        var form = fields; form["st"] = token
        let response = try await request(path, token: token, body: Data(Self.form(form).utf8), contentType: "application/x-www-form-urlencoded; charset=utf-8")
        guard response.int("ok") == 1 else { throw ServiceError.invalid }
        return response
    }

    func like(_ post: Post) async throws {
        try await write(post.liked ? "api/attitudes/destroy" : "api/attitudes/create", ["id": post.id, "attitude": "heart"], token: account().token)
    }

    func like(_ comment: Reply) async throws {
        try await write(comment.liked ? "comment/dislike" : "comment/like", ["id": comment.id], token: account().token)
    }

    @discardableResult func send(_ action: Writing, text: String, photos: [Data]) async throws -> Reply? {
        let token = try await account().token
        guard !token.isEmpty else { throw ServiceError.signIn }
        var fields = ["content": text], path: String
        switch action {
        case .publish:
            path = "api/statuses/update"; fields["visible"] = "0"
            var ids: [String] = []
            for photo in photos { ids.append(try await upload(photo, token: token)) }
            if !ids.isEmpty { fields["pic_ids"] = ids.joined(separator: ",") }
        case .comment(let post): path = "api/comments/create"; fields["id"] = post.id; fields["mid"] = post.mid
        case .reply(let post, let target):
            path = "api/comments/reply"; fields["id"] = post.id; fields["mid"] = post.mid; fields["cid"] = target.id
        case .repost(let post): path = "api/statuses/repost"; fields["id"] = post.id; fields["mid"] = post.mid
        case .message(let conversation): path = conversation.isGroup ? "api/groupchat/send" : "api/chat/send"; fields[conversation.isGroup ? "gid" : "uid"] = conversation.recipient
        }
        let response = try await write(path, fields, token: token)
        if case .reply = action { return Reply(response.object("data")) }
        return nil
    }

    private func upload(_ jpeg: Data, token: String) async throws -> String {
        let boundary = "Cobo-" + UUID().uuidString
        var payload = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"st\"\r\n\r\n\(token)\r\n--\(boundary)\r\nContent-Disposition: form-data; name=\"pic\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        payload.append(jpeg); payload.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let json = try await request("api/statuses/uploadPic", token: token, body: payload, contentType: "multipart/form-data; boundary=\(boundary)")
        guard let id = json.string("pic_id").nonempty ?? json.object("data").string("pic_id").nonempty else { throw ServiceError.invalid }; return id
    }
}
