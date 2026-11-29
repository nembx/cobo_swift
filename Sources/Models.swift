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

    struct Run: Codable, Hashable { let text: String, link: URL?; var emoji: URL? = nil }

    private static let imageTag = try! NSRegularExpression(pattern: #"(?is)<img\b[^>]*>"#)
    private static let imageSource = try! NSRegularExpression(pattern: #"(?i)\bsrc\s*=\s*(["'])(.*?)\1"#)
    private static let token = try! NSRegularExpression(pattern: #"https?://[^\s<>\[\]，。！？、；（）]+(?<![.,!?:;)])|#[^#\n]+#|(?<![a-z0-9_.%+-])@[\p{L}\p{M}\p{N}_·-]+|\[[^\[\]\n]{1,32}\]"#, options: .caseInsensitive)
    private static let emotions: [String: URL] = {
        guard let file = Bundle.main.url(forResource: "weibo_emotions", withExtension: "json"), let data = try? Data(contentsOf: file) else { return [:] }
        return (try? JSONDecoder().decode([String: URL].self, from: data)) ?? [:]
    }()

    private static func plainRuns(_ value: String, link: URL?, detectLinks: Bool) -> [Run] {
        let source = value as NSString
        var runs: [Run] = [], offset = 0
        for match in token.matches(in: value, range: NSRange(location: 0, length: source.length)) {
            let label = source.substring(with: match.range)
            var destination = link, emoji: URL?
            if label.hasPrefix("[") { emoji = emotions[label] }
            else if detectLinks {
                if label.hasPrefix("@") { destination = URL(string: "https://m.weibo.cn/n/")?.appendingPathComponent(String(label.dropFirst())) }
                else if label.hasPrefix("#") {
                    var parts = URLComponents(string: "https://m.weibo.cn/search")!
                    parts.queryItems = [URLQueryItem(name: "containerid", value: "100103type=1&q=" + label)]; destination = parts.url
                } else { destination = label.mediaURL }
            }
            guard destination != nil || emoji != nil else { continue }
            if match.range.location > offset { runs.append(Run(text: source.substring(with: NSRange(location: offset, length: match.range.location - offset)), link: link)) }
            runs.append(Run(text: label, link: destination, emoji: emoji)); offset = NSMaxRange(match.range)
        }
        if offset < source.length { runs.append(Run(text: source.substring(from: offset), link: link)) }
        return runs
    }

    private static func contentRuns(_ html: String, link: URL? = nil, detectLinks: Bool = true) -> [Run] {
        let source = html as NSString
        var runs: [Run] = [], offset = 0
        func appendText(to end: Int) {
            guard end > offset else { return }
            let plain = text(source.substring(with: NSRange(location: offset, length: end - offset)), trim: false)
            runs += plainRuns(plain, link: link, detectLinks: detectLinks)
        }
        for match in imageTag.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            appendText(to: match.range.location); offset = NSMaxRange(match.range)
            let tag = source.substring(with: match.range), label = text(tag, trim: false)
            guard !label.isEmpty else { continue }
            let url = imageSource.firstMatch(in: tag, range: NSRange(tag.startIndex..., in: tag)).flatMap { (tag as NSString).substring(with: $0.range(at: 2)).replacingOccurrences(of: "&amp;", with: "&").mediaURL }
            runs.append(Run(text: label, link: link, emoji: url ?? emotions[label]))
        }
        appendText(to: source.length)
        return runs
    }

    static func runs(_ html: String) -> [Run]? {
        guard html.contains("<") || html.contains("[") || html.contains("@") || html.contains("#") || html.contains("://") else { return nil }
        let source = html as NSString
        var runs: [Run] = [], offset = 0
        for match in anchor.matches(in: html, range: NSRange(location: 0, length: source.length)) {
            let before = source.substring(with: NSRange(location: offset, length: match.range.location - offset))
            runs += contentRuns(before)
            let href = source.substring(with: match.range(at: 2)).replacingOccurrences(of: "&amp;", with: "&")
            let link = href.nonempty.flatMap { URL(string: $0, relativeTo: URL(string: "https://m.weibo.cn/"))?.absoluteURL.absoluteString.mediaURL }
            runs += contentRuns(source.substring(with: match.range(at: 3)), link: link, detectLinks: false)
            offset = NSMaxRange(match.range)
        }
        if offset < source.length { runs += contentRuns(source.substring(from: offset)) }
        return runs.contains { $0.link != nil || $0.emoji != nil } ? runs : nil
    }
}

struct Author: Codable, Hashable, Identifiable {
    let id: String, name: String
    let avatar: URL?

    init(_ json: JSONObject) {
        id = json.string("idstr").nonempty ?? json.string("id")
        name = json.string("screen_name").nonempty ?? "微博用户"
        avatar = ["profile_image_url", "avatar_hd", "avatar_large", "avatar", "round_profile_image_url"]
            .lazy.compactMap { json.string($0).mediaURL }.first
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

    private static func parse(_ item: JSONObject) -> Picture? {
        let thumb = item.string("url").mediaURL ?? item.object("thumbnail").string("url").mediaURL ?? item.object("bmiddle").string("url").mediaURL
        let large = item.object("large").string("url").mediaURL ?? item.object("largest").string("url").mediaURL
        guard let preview = thumb ?? large else { return nil }
        let type = item.string("type").lowercased()
        var live: URL?
        if type.isEmpty || type == "livephoto" { live = item.string("videoSrc").mediaURL ?? item.string("video").mediaURL ?? item.string("video_hd").mediaURL }
        if let url = live, url.host?.hasSuffix(".sinaimg.cn") == true, url.pathExtension.lowercased() == "mov", url.query == nil {
            var parts = URLComponents(string: "https://video.weibo.com/media/play")!
            parts.queryItems = [URLQueryItem(name: "livephoto", value: url.absoluteString)]; live = parts.url
        }
        return Picture(thumbnail: preview, original: large ?? preview, live: live)
    }

    static func pictures(in json: JSONObject) -> [Picture] {
        let mobile = json.objects("pics").lazy.compactMap(parse).prefix(9)
        if !mobile.isEmpty { return Array(mobile) }
        let infos = json.object("pic_infos"), ids = json["pic_ids"] as? [String]
        return (ids ?? infos.keys.sorted()).lazy.compactMap { id -> Picture? in
            if let picture = parse(infos.object(id)) { return picture }
            guard !id.isEmpty, id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else { return nil }
            let host = URL(string: "https://wx1.sinaimg.cn/")!
            return Picture(thumbnail: host.appendingPathComponent("orj360/" + id + ".jpg"), original: host.appendingPathComponent("large/" + id + ".jpg"), live: nil)
        }.prefix(9).map { $0 }
    }
}

struct VideoMedia: Hashable {
    let stream: URL?, title: String?, posters: [URL]
}

struct PostBody: Codable, Hashable {
    let text: String, author: Author
    let runs: [Markup.Run]?
    var pictures: [Picture]
    let video: URL?
    let videoPoster: URL?, videoTitle: String?
    private let otherVideoPosters: [URL]?, isVideoPage: Bool?

    var videoMedia: VideoMedia? {
        guard video != nil || isVideoPage == true else { return nil }
        return VideoMedia(stream: video, title: videoTitle, posters: [videoPoster].compactMap { $0 } + (otherVideoPosters ?? []))
    }

    init(_ json: JSONObject) {
        author = Author(json.object("user"))
        let html = json.object("longText").string("longTextContent").nonempty ?? json.string("longTextContent").nonempty ?? json.string("text").nonempty ?? json.string("text_raw")
        text = Markup.text(html); runs = Markup.runs(html)
        pictures = Picture.pictures(in: json)
        let page = json.object("page_info")
        guard !page.isEmpty else { video = nil; videoPoster = nil; videoTitle = nil; otherVideoPosters = nil; isVideoPage = nil; return }
        let media = page.object("media_info"), urls = page.object("urls")
        let streams = ["stream_url_hd", "stream_url", "mp4_720p_mp4", "mp4_hd_url", "mp4_sd_url"].map { media.string($0) }
            + media.objects("playback_list").map { $0.object("play_info").string("url") }
            + ["mp4_720p_mp4", "mp4_hd_mp4", "mp4_ld_mp4", "hevc_mp4_hd", "stream_url_hd", "stream_url"].map { urls.string($0) }
        video = streams.lazy.compactMap(\.mediaURL).first
        let declared = [page.string("type"), page.string("object_type")].contains { $0.lowercased() == "video" }
            || page.string("object_id").hasPrefix("1034:")
        isVideoPage = declared ? true : nil
        if video != nil || declared {
            func image(_ object: JSONObject, _ key: String) -> String { object.object(key).string("url").nonempty ?? object.string(key) }
            let card = page.object("card_info")
            var covers = [image(page, "page_pic"), image(page, "media_pic_url"), image(card, "pic_url"), image(card, "page_pic")]
            for info in [media.object("pic_info"), page.object("pic_info")] { covers += ["pic_big", "pic_middle", "pic_small"].map { image(info, $0) } }
            covers += [image(page, "pic"), image(page, "thumb_pic"), image(media, "poster"), image(card, "pic"), json.string("bmiddle_pic"), json.string("thumbnail_pic")]
            if let picture = pictures.first { covers.append(picture.thumbnail.absoluteString) }
            var posters: [URL] = []
            for cover in covers {
                guard let url = cover.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "&amp;", with: "&").mediaURL else { continue }
                let path = url.path.lowercased()
                guard !path.contains("timeline_card_small_"), !(url.host == "h5.sinaimg.cn" && path.hasPrefix("/upload/") && path.contains("_default.")), !posters.contains(url) else { continue }
                posters.append(url)
            }
            videoPoster = posters.first; otherVideoPosters = posters.count > 1 ? Array(posters.dropFirst()) : nil
            let titles = ["page_title", "title", "content1"].map { page.string($0) } + [media.string("kol_title"), media.string("next_title")]
            videoTitle = titles.lazy.compactMap { Markup.text($0).trimmingCharacters(in: .whitespacesAndNewlines).nonempty }.first
        } else { videoPoster = nil; otherVideoPosters = nil; videoTitle = nil }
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
    private let quoteHeader: Header?
    let editCount: Int?
    var likes: Int, comments: Int, reposts: Int, liked: Bool
    var permalink: URL { URL(string: "https://m.weibo.cn")!.appendingPathComponent("detail").appendingPathComponent(id) }

    var quotedPost: Post? {
        guard let quoteHeader, let quote else { return nil }
        return Post(header: quoteHeader, body: quote)
    }

    init?(_ json: JSONObject) {
        guard let header = Header(json) else { return nil }
        let quoted = json["retweeted_status"] as? JSONObject
        self.init(header: header, body: PostBody(json), quote: quoted.map(PostBody.init), quoteHeader: quoted.flatMap(Header.init))
    }

    private init(header: Header, body: PostBody, quote: PostBody? = nil, quoteHeader: Header? = nil) {
        id = header.id; mid = header.mid; created = header.created; source = header.source; editCount = header.editCount
        likes = header.likes; liked = header.liked; comments = header.comments; reposts = header.reposts
        self.body = body; self.quote = quote; self.quoteHeader = quoteHeader
    }

    private struct Header: Codable, Hashable {
        let id: String, mid: String, created: WeiboTime, source: String, editCount: Int?
        let likes: Int, comments: Int, reposts: Int, liked: Bool

        init?(_ json: JSONObject) {
            guard let identifier = json.string("idstr").nonempty ?? json.string("id").nonempty else { return nil }
            id = identifier; mid = json.string("mid").nonempty ?? identifier
            created = WeiboTime(json.string("created_at")); source = Markup.text(json.string("source")); editCount = Int(json.string("edit_count"))
            likes = json.int("attitudes_count"); comments = json.int("comments_count"); reposts = json.int("reposts_count")
            liked = json.int("attitudes_status") > 0 || json.int("liked") > 0
        }
    }
}

struct Reply: Identifiable, Hashable {
    let id: String, author: Author, text: String, date: WeiboTime
    let runs: [Markup.Run]?
    let preview: [Reply], replyCount: Int
    var liked: Bool, likes: Int

    init?(_ json: JSONObject) {
        self.init(json, includePreview: true)
    }

    private init?(_ json: JSONObject, includePreview: Bool) {
        guard let identifier = json.string("idstr").nonempty ?? json.string("id").nonempty else { return nil }
        let html = json.string("text")
        id = identifier; author = Author(json.object("user")); text = Markup.text(html); runs = Markup.runs(html); date = WeiboTime(json.string("created_at"))
        preview = includePreview ? json.objects("comments").compactMap { Reply($0, includePreview: false) } : []
        replyCount = max(json.int("total_number"), preview.count)
        liked = json.int("liked") > 0 || json.int("like_state") > 0 || json.int("attitudes_status") > 0
        likes = json["like_count"] == nil ? json.int("like_counts") : json.int("like_count")
    }
}

struct Page<Item> {
    let items: [Item], next: String?
}

struct EditVersion: Hashable, Identifiable {
    let date: WeiboTime, body: PostBody, note: String?
    var id: Self { self }

    init?(_ json: JSONObject) {
        date = WeiboTime(json.string("created_at")); body = PostBody(json)
        note = json["history_type"] == nil ? nil : body.text.nonempty
        guard !body.text.isEmpty || !body.pictures.isEmpty else { return nil }
    }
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
