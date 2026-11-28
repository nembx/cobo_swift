import Foundation

typealias JSONObject = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String {
        self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? ""
    }

    func object(_ key: String) -> JSONObject { self[key] as? JSONObject ?? [:] }
    func objects(_ key: String) -> [JSONObject] { self[key] as? [JSONObject] ?? [] }
    func int(_ key: String) -> Int { Int(string(key)) ?? 0 }
}

extension String {
    var nonempty: String? { isEmpty ? nil : self }
    var cursor: String? { self == "0" ? nil : nonempty }
    var mediaURL: URL? {
        guard !isEmpty, var parts = URLComponents(string: self), parts.host?.isEmpty == false,
              parts.scheme == nil || ["http", "https"].contains(parts.scheme?.lowercased() ?? "") else { return nil }
        parts.scheme = "https"
        return parts.url
    }
}

enum Markup {
    private static let anchor = try! NSRegularExpression(pattern: #"(?is)<a\b[^>]*?\bhref\s*=\s*(["'])(.*?)\1[^>]*>(.*?)</a\s*>"#)
    private static let pattern = try! NSRegularExpression(pattern: #"(?is)<br\s*/?>|</p\s*>|<img\b[^>]*>|<[^>]*>|&(?:#x[0-9a-f]+|#[0-9]+|[a-z]+);"#)
    private static let alt = try! NSRegularExpression(pattern: #"(?i)\balt\s*=\s*(["'])(.*?)\1"#)
    private static let entities = ["&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&apos;": "'", "&nbsp;": " "]

    static func text(_ html: String, trim: Bool = true) -> String {
        guard html.contains("<") || html.contains("&") else { return html }
        let source = html as NSString
        var result = "", offset = 0
        for match in pattern.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            let range = match.range
            result += source.substring(with: NSRange(location: offset, length: range.location - offset))
            let token = source.substring(with: range), lower = token.lowercased()
            if lower.hasPrefix("<br") || lower.hasPrefix("</p") { result += "\n" }
            else if lower.hasPrefix("<img"), let attribute = alt.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)) {
                result += (token as NSString).substring(with: attribute.range(at: 2))
            } else if token.hasPrefix("&") {
                if let replacement = entities[lower] { result += replacement }
                else if lower.hasPrefix("&#"), let number = UInt32(lower.dropFirst(lower.hasPrefix("&#x") ? 3 : 2).dropLast(), radix: lower.hasPrefix("&#x") ? 16 : 10), let scalar = UnicodeScalar(number) { result.unicodeScalars.append(scalar) }
                else { result += token }
            }
            offset = NSMaxRange(range)
        }
        result += source.substring(from: offset)
        return trim ? result.trimmingCharacters(in: .whitespacesAndNewlines) : result
    }

    struct Run: Codable, Hashable { let text: String, link: URL? }

    static func runs(_ html: String) -> [Run]? {
        guard html.localizedCaseInsensitiveContains("<a") else { return nil }
        let source = html as NSString
        var runs: [Run] = [], offset = 0
        for match in anchor.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            let before = source.substring(with: NSRange(location: offset, length: match.range.location - offset))
            if !before.isEmpty { runs.append(Run(text: text(before, trim: false), link: nil)) }
            let href = source.substring(with: match.range(at: 2)).replacingOccurrences(of: "&amp;", with: "&")
            let link = URL(string: href, relativeTo: URL(string: "https://m.weibo.cn/"))?.absoluteURL.absoluteString.mediaURL
            runs.append(Run(text: text(source.substring(with: match.range(at: 3)), trim: false), link: link))
            offset = NSMaxRange(match.range)
        }
        guard !runs.isEmpty else { return nil }
        if offset < source.length { runs.append(Run(text: text(source.substring(from: offset), trim: false), link: nil)) }
        return runs
    }
}

struct Author: Codable, Hashable, Identifiable {
    let id: String, name: String
    let avatar: URL?

    init(_ json: JSONObject) {
        id = json.string("idstr").nonempty ?? json.string("id")
        name = json.string("screen_name").nonempty ?? "微博用户"
        avatar = json.string("profile_image_url").mediaURL ?? json.string("avatar_hd").mediaURL
    }
}

struct ProfileInfo {
    let author: Author, bio: String, friends: String, fans: String
    let posts: String?
    let cover: URL?
    var following: Bool

    init?(_ info: JSONObject, for uid: String) {
        author = Author(info)
        guard !uid.isEmpty, author.id == uid else { return nil }
        bio = Markup.text(info.string("description"))
        friends = info.string("follow_count").nonempty ?? info.string("friends_count")
        fans = info.string("followers_count_str").nonempty ?? info.string("followers_count")
        posts = info.string("statuses_count").nonempty
        cover = info.string("cover_image_phone").split(separator: ";").lazy.compactMap { String($0).trimmingCharacters(in: .whitespacesAndNewlines).mediaURL }.first
            ?? info.string("cover_image").mediaURL
        following = info.int("following") > 0
    }
}

struct Picture: Codable, Hashable {
    let thumbnail: URL, original: URL
    let live: URL?
}

struct PostBody: Codable, Hashable {
    let text: String, author: Author
    let runs: [Markup.Run]?
    var pictures: [Picture]
    let video: URL?
    let videoPoster: URL?, videoTitle: String?

    init(_ json: JSONObject) {
        author = Author(json.object("user"))
        let html = json.object("longText").string("longTextContent").nonempty ?? json.string("longTextContent").nonempty ?? json.string("text")
        text = Markup.text(html); runs = Markup.runs(html)
        pictures = json.objects("pics").prefix(9).compactMap { item in
            let thumb = item.string("url").mediaURL ?? item.object("thumbnail").string("url").mediaURL
            let large = item.object("large").string("url").mediaURL ?? item.object("largest").string("url").mediaURL
            guard let preview = thumb ?? large else { return nil }
            return Picture(thumbnail: preview, original: large ?? preview, live: item.string("videoSrc").mediaURL ?? item.string("video").mediaURL)
        }
        let page = json.object("page_info")
        guard !page.isEmpty else { video = nil; videoPoster = nil; videoTitle = nil; return }
        let media = page.object("media_info"), urls = page.object("urls")
        let streams = ["stream_url_hd", "stream_url", "mp4_720p_mp4", "mp4_hd_url", "mp4_sd_url"].map { media.string($0) }
            + media.objects("playback_list").map { $0.object("play_info").string("url") }
            + ["mp4_720p_mp4", "mp4_hd_mp4", "mp4_ld_mp4", "hevc_mp4_hd", "stream_url_hd", "stream_url"].map { urls.string($0) }
        video = streams.lazy.compactMap(\.mediaURL).first
        if video != nil {
            let imageInfo = media.object("pic_info")
            let covers = [page.object("page_pic").string("url"), page.string("page_pic")]
                + ["pic_big", "pic_middle", "pic_small"].map { imageInfo.object($0).string("url") }
                + [page.string("pic"), page.string("thumb_pic"), media.string("poster")]
            videoPoster = covers.lazy.compactMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).mediaURL }.first ?? pictures.first?.thumbnail
            let titles = ["page_title", "title", "content1"].map { page.string($0) } + [media.string("kol_title"), media.string("next_title")]
            videoTitle = titles.lazy.compactMap { Markup.text($0).trimmingCharacters(in: .whitespacesAndNewlines).nonempty }.first
        } else { videoPoster = nil; videoTitle = nil }
    }

    var detailText: AttributedString {
        guard let runs else { return AttributedString(text) }
        return runs.reduce(into: AttributedString()) { result, run in
            var part = AttributedString(run.text); part.link = run.link; result.append(part)
        }
    }
}

struct Post: Codable, Identifiable, Hashable {
    let id: String, mid: String, created: WeiboTime, source: String
    var body: PostBody
    let quote: PostBody?
    var likes: Int, comments: Int, reposts: Int, liked: Bool
    var permalink: URL { URL(string: "https://m.weibo.cn")!.appendingPathComponent("detail").appendingPathComponent(id) }

    init?(_ json: JSONObject) {
        guard let identifier = json.string("idstr").nonempty ?? json.string("id").nonempty else { return nil }
        id = identifier
        mid = json.string("mid").nonempty ?? identifier
        created = WeiboTime(json.string("created_at"))
        source = Markup.text(json.string("source"))
        body = PostBody(json)
        quote = (json["retweeted_status"] as? JSONObject).map(PostBody.init)
        likes = json.int("attitudes_count"); comments = json.int("comments_count"); reposts = json.int("reposts_count")
        liked = json.int("attitudes_status") > 0 || json.int("liked") > 0
    }
}

struct Reply: Identifiable, Hashable {
    let id: String, author: Author, text: String, date: WeiboTime
    let preview: [Reply], replyCount: Int
    var liked: Bool, likes: Int

    init?(_ json: JSONObject) {
        self.init(json, includePreview: true)
    }

    private init?(_ json: JSONObject, includePreview: Bool) {
        guard let identifier = json.string("idstr").nonempty ?? json.string("id").nonempty else { return nil }
        id = identifier; author = Author(json.object("user")); text = Markup.text(json.string("text")); date = WeiboTime(json.string("created_at"))
        preview = includePreview ? json.objects("comments").compactMap { Reply($0, includePreview: false) } : []
        replyCount = max(json.int("total_number"), preview.count)
        liked = json.int("liked") > 0 || json.int("like_state") > 0 || json.int("attitudes_status") > 0
        likes = json["like_count"] == nil ? json.int("like_counts") : json.int("like_count")
    }
}

struct Page<Item> {
    let items: [Item], next: String?
}

enum Feed: Hashable {
    case recommended, following, search(String), user(Author)

    var title: String {
        switch self {
        case .recommended: "推荐"
        case .following: "关注"
        case .search(let term): term
        case .user(let author): author.name
        }
    }

    var needsAccount: Bool { self == .following }
}

enum FeedParser {
    static func parse(_ data: JSONObject, feed: Feed, cursor: String?) -> Page<Post> {
        var posts: [Post] = []
        func append(_ object: JSONObject) {
            guard !object.string("mark").contains("WeiboAD"), let post = Post(object) else { return }
            if case .user(let author) = feed, post.body.author.id != author.id { return }
            posts.append(post)
        }
        func collect(_ cards: [JSONObject]) {
            for card in cards where !card.string("mark").contains("WeiboAD") {
                if let item = card["mblog"] as? JSONObject { append(item) }
                collect(card.objects("card_group"))
            }
        }
        let next: String?
        if feed.needsAccount {
            data.objects("statuses").forEach(append)
            next = data.string("max_id").nonempty ?? data.string("since_id").nonempty
        } else {
            collect(data.objects("cards"))
            if case .search = feed { next = posts.isEmpty ? nil : String((Int(cursor ?? "1") ?? 1) + 1) }
            else { next = data.object("cardlistInfo").string("since_id").nonempty ?? data.object("pageInfo").string("since_id").nonempty }
        }
        return Page(items: posts, next: next == cursor ? nil : next?.cursor)
    }
}
