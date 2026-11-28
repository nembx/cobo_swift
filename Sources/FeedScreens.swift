import SwiftUI

struct HomeScreen: View {
    @Binding var refresh: UUID?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var feed = Feed.recommended

    var body: some View {
        FeedScreen(feed: feed, refresh: $refresh).id(feed)
        .navigationTitle("微博").navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottomTrailing) {
            if ProcessInfo.processInfo.arguments.contains("-measure-scroll") { ScrollProbe().frame(width: 2, height: 2) }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                if typeSize.isAccessibilitySize { channels.pickerStyle(.menu) }
                else { channels.pickerStyle(.segmented).fixedSize() }
            }
            ToolbarItem(placement: .primaryAction) { NavigationLink(value: Route.discover) { Label("搜索与发现", systemImage: "magnifyingglass") } }
        }
    }

    private var channels: some View {
        Picker("时间线", selection: $feed) { ForEach([Feed.recommended, .following, .circle], id: \.self) { Text($0.title).tag($0) } }
    }
}

struct FeedScreen: View {
    let feed: Feed
    var refresh: Binding<UUID?> = .constant(nil)
    @Environment(Client.self) private var client
    var body: some View {
        if feed.needsAccount && !client.signedIn { LoginPrompt() }
        else {
            PagedList(empty: "没有找到微博", refresh: refresh, restore: { await client.cachedFeed(feed) }, fetch: { try await client.timeline(feed, cursor: $0) }) {
                if case .user(let author) = feed { ProfileHeader(author: author).coboReadingCard() }
            } row: { PostRow(original: $0) }
                .accessibilityIdentifier("post-list")
        }
    }
}

struct PostRow: View {
    let original: Post
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    var body: some View {
        let post = client.changedPosts[original.id] ?? original
        VStack(alignment: .leading, spacing: 9) {
            AuthorLine(author: post.body.author, subtitle: [post.created, post.source].filter { !$0.isEmpty }.joined(separator: " · "))
            Button { navigate(.post(post)) } label: {
                Text(post.body.text.nonempty ?? "查看微博").lineLimit(6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("open-post-" + post.id)
            if let quote = post.quote {
                Button { navigate(.post(post)) } label: { QuoteText(quote: quote, limit: 3) }.buttonStyle(.plain)
            }
            PostMedia(bodyContent: post.body.pictures.isEmpty && post.body.video == nil ? post.quote ?? post.body : post.body)
            Button { navigate(.post(post)) } label: {
                HStack {
                    Label("\(post.reposts)", systemImage: "arrowshape.turn.up.right")
                    Spacer()
                    Label("\(post.comments)", systemImage: "bubble.right")
                    Spacer()
                    Label("\(post.likes)", systemImage: post.liked ? "heart.fill" : "heart").foregroundStyle(post.liked ? Color.pink : .secondary)
                }.font(.footnote).monospacedDigit().foregroundStyle(.secondary).padding(.top, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("查看微博互动")
        }.coboReadingCard()
        .contextMenu {
            ReadingButton(post: post)
            Button("本地收藏 / 取消收藏", systemImage: "bookmark") { client.bookmark(post) }
            ShareLink(item: post.permalink)
        }
    }
}

struct AuthorLine: View {
    let author: Author, subtitle: String
    @Environment(\.navigate) private var navigate
    var body: some View {
        Button { if !author.id.isEmpty { navigate(.author(author)) } } label: {
            HStack {
                RemoteImage(url: author.avatar, pixels: 120, symbol: "person.fill").frame(width: 38, height: 38).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(author.name).font(.headline)
                    if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
        }.buttonStyle(.plain)
    }
}

struct QuoteText: View {
    let quote: PostBody, limit: Int?
    var body: some View {
        (Text("@\(quote.author.name)  ").fontWeight(.semibold) + Text(quote.text)).lineLimit(limit).font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(CoboDesign.canvas, in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct PhotoIndex: Identifiable { let id: Int }

struct PostPhotoGrid: Layout {
    let columns: Int
    private let gap: CGFloat = 3

    func geometry(width: CGFloat, count: Int) -> (tile: CGSize, size: CGSize) {
        let available = min(500, max(0, width)).rounded(.down)
        let tileWidth = max(0, ((available - CGFloat(columns - 1) * gap) / CGFloat(columns)).rounded(.down))
        let tileHeight = columns == 1 ? (tileWidth / 1.8).rounded(.down) : tileWidth
        let rows = (count + columns - 1) / columns
        return (CGSize(width: tileWidth, height: tileHeight), CGSize(width: available, height: CGFloat(rows) * tileHeight + CGFloat(max(0, rows - 1)) * gap))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        geometry(width: proposal.width ?? 320, count: subviews.count).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let tile = geometry(width: bounds.width, count: subviews.count).tile
        for (index, subview) in subviews.enumerated() {
            let origin = CGPoint(x: bounds.minX + CGFloat(index % columns) * (tile.width + gap), y: bounds.minY + CGFloat(index / columns) * (tile.height + gap))
            subview.place(at: origin, anchor: .topLeading, proposal: ProposedViewSize(tile))
        }
    }
}

struct PostMedia: View {
    let bodyContent: PostBody
    @Environment(\.displayScale) private var scale
    @State private var selected: PhotoIndex?
    @State private var movie = false
    var body: some View {
        let pictures = bodyContent.pictures
        if !pictures.isEmpty {
            let columns = pictures.count == 1 ? 1 : pictures.count <= 4 ? 2 : 3
            PostPhotoGrid(columns: columns) {
                ForEach(pictures.indices, id: \.self) { index in
                    Button { selected = PhotoIndex(id: index) } label: {
                        Color.clear
                            .overlay { RemoteImage(url: pictures[index].thumbnail, pixels: Int((columns == 1 ? 320 : 150) * scale)).allowsHitTesting(false) }
                            .overlay(alignment: .bottomLeading) { if pictures[index].live != nil { Image(systemName: "livephoto").padding(4).background(.thinMaterial, in: Capsule()) } }
                            .clipShape(RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("查看第 \(index + 1) 张图片")
                }
            }
            .fullScreenCover(item: $selected) { MediaGallery(pictures: pictures, selection: $0.id) }
        }
        if let video = bodyContent.video {
            Button("播放视频", systemImage: "play.circle.fill") { movie = true }.buttonStyle(.bordered)
                .sheet(isPresented: $movie) { MovieScreen(url: video) }
        }
    }
}

struct DiscoverScreen: View {
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    @State private var text = ""
    private func submit() { if let term = text.trimmingCharacters(in: .whitespacesAndNewlines).nonempty { navigate(.search(term)) } }
    var body: some View {
        PagedList(empty: "暂无热搜", fetch: { _ in
            let terms = try await client.api.trends(); return Page(items: terms.enumerated().map { Trend(rank: $0.offset + 1, id: $0.element) }, next: nil)
        }) { Label("实时热搜", systemImage: "flame.fill").font(.headline).padding(.vertical, 4).listRowBackground(Color.clear).listRowSeparator(.hidden) } row: { item in
            Button { navigate(.search(item.id)) } label: {
                HStack(spacing: 12) {
                    Text("\(item.rank)").font(.headline.monospacedDigit()).foregroundStyle(item.rank <= 3 ? Color.orange : .secondary).frame(minWidth: 26)
                    Text(item.id); Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).coboReadingCard()
        }
        .navigationTitle("发现").searchable(text: $text, prompt: "搜索微博或话题").onSubmit(of: .search, submit)
    }
    private struct Trend: Identifiable { let rank: Int, id: String }
}
