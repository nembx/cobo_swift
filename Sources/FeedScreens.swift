import SwiftUI

struct HomeScreen: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var feed = Feed.recommended

    var body: some View {
        FeedScreen(feed: feed).id(feed)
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
        Picker("时间线", selection: $feed) { ForEach([Feed.recommended, .following], id: \.self) { Text($0.title).tag($0) } }
    }
}

struct FeedScreen: View {
    let feed: Feed
    @Environment(Client.self) private var client
    var body: some View {
        if feed.needsAccount && !client.signedIn { LoginPrompt() }
        else {
            PagedList(empty: "没有找到微博", restore: { await client.cachedFeed(feed) }, fetch: { try await client.timeline(feed, cursor: $0) }) {
                if case .user(let author) = feed {
                    ProfileHeader(author: author).listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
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
            AuthorLine(author: post.body.author, timestamp: post.created, subtitle: post.source)
            Button { navigate(.post(post)) } label: {
                Text(post.body.text.nonempty ?? "查看微博").lineLimit(6).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("open-post-" + post.id)
            PostMedia(bodyContent: post.body)
            if let quote = post.quote { QuoteBlock(quote: quote, limit: 3) { navigate(.post(post)) } }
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
    let author: Author
    var timestamp: WeiboTime? = nil, subtitle = ""
    @Environment(\.navigate) private var navigate
    var body: some View {
        Button { if !author.id.isEmpty { navigate(.author(author)) } } label: {
            HStack {
                RemoteImage(url: author.avatar, pixels: 120, symbol: "person.fill").frame(width: 38, height: 38).clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(author.name).font(.headline)
                    if let timestamp, let date = timestamp.date, Date.now.timeIntervalSince(date) < 86400 {
                        TimelineView(.periodic(from: min(date, .now), by: 60)) { _ in metadata(timestamp.label()) }
                    } else { metadata(timestamp?.label() ?? "") }
                }
            }
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func metadata(_ time: String) -> some View {
        let text = [time, subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        if !text.isEmpty { Text(text).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
    }
}

struct QuoteBlock: View {
    let quote: PostBody, limit: Int?
    var open: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let text = (Text("@\(quote.author.name)  ").fontWeight(.semibold) + Text(quote.text)).lineLimit(limit).font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            if let open { Button(action: open) { text }.buttonStyle(.plain) } else { text }
            PostMedia(bodyContent: quote)
        }.padding(10).background(CoboDesign.canvas, in: RoundedRectangle(cornerRadius: 10))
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
            Button { movie = true } label: {
                Color(white: 0.16).aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay {
                        if let poster = bodyContent.videoPoster { RemoteImage(url: poster, pixels: Int(390 * scale), symbol: "film").id(poster) }
                    }
                    .overlay(alignment: .bottomLeading) {
                        if let title = bodyContent.videoTitle {
                            Text(title).font(.subheadline.weight(.medium)).lineLimit(2).padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .overlay { Image(systemName: "play.fill").font(.title3).frame(width: 46, height: 46).background(.black.opacity(0.55), in: Circle()) }
                    .foregroundStyle(.white).clipShape(RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("播放视频").accessibilityValue(bodyContent.videoTitle ?? "")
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
