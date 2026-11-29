import SwiftUI

private enum TimelineAnchor { case top }

struct HomeScreen: View {
    @Binding var refresh: UUID?
    @Binding var scrolled: Bool
    let topRequest: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feed = Feed.recommended

    var body: some View {
        ScrollViewReader { proxy in
            let channel = feed
            let position = Binding(get: { scrolled }, set: { if feed == channel { scrolled = $0 } })
            let timeline = FeedScreen(feed: channel, refresh: $refresh, homeScrolled: position).id(channel)
                .environment(\.defaultMinListRowHeight, 1)
            Group {
                if #available(iOS 18, *) {
                    timeline.onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 88 } action: { _, away in position.wrappedValue = away }
                } else { timeline }
            }.onChange(of: topRequest) {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) { proxy.scrollTo(TimelineAnchor.top, anchor: .top) }
            }
        }
        .navigationTitle("微博").navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottomTrailing) {
            if ProcessInfo.processInfo.arguments.contains("-measure-scroll") { ScrollProbe().frame(width: 2, height: 2) }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                if typeSize.isAccessibilitySize { channels.pickerStyle(.menu) }
                else { channels.pickerStyle(.segmented).frame(width: 192) }
            }
            ToolbarItem(placement: .primaryAction) { NavigationLink(value: Route.discover) { Label("搜索与发现", systemImage: "magnifyingglass") } }
        }
    }

    private var channels: some View {
        Picker("时间线", selection: $feed) { ForEach([Feed.recommended, .following], id: \.self) { Text($0.title).tag($0) } }
            .onChange(of: feed) { refresh = nil; scrolled = false }
    }
}

struct FeedScreen: View {
    let feed: Feed
    var refresh: Binding<UUID?> = .constant(nil)
    var homeScrolled: Binding<Bool>?
    @State private var profile: ProfileInfo?
    @Environment(Client.self) private var client
    var body: some View {
        if feed.needsAccount && !client.signedIn { LoginPrompt() }
        else {
            PagedList(empty: "没有找到微博", refresh: refresh, restore: { await client.cachedFeed(feed) }, fetch: { try await client.timeline(feed, cursor: $0) }) {
                if let homeScrolled {
                    let anchor = Color.clear.frame(height: 1).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                        .listRowSeparator(.hidden).accessibilityHidden(true).id(TimelineAnchor.top)
                    if #available(iOS 18, *) { anchor }
                    else { anchor.onAppear { homeScrolled.wrappedValue = false }.onDisappear { homeScrolled.wrappedValue = true } }
                } else if case .user(let author) = feed {
                    ProfileHeader(author: author, info: $profile).listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        .listRowBackground(Color.clear).listRowSeparator(.hidden)
                }
            } row: { PostRow(original: $0, timeline: homeScrolled != nil) }
                .accessibilityIdentifier("post-list")
        }
    }
}

struct PostRow: View {
    let original: Post
    var timeline = false
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    var body: some View {
        let post = client.changedPosts[original.id] ?? original
        VStack(alignment: .leading, spacing: 9) {
            AuthorLine(author: post.body.author, timestamp: post.created, subtitle: post.source)
            WeiboText(text: post.body.text, runs: post.body.runs, limit: 6, openPost: { navigate(.post(post)) })
                .accessibilityIdentifier("open-post-" + post.id)
            PostMedia(bodyContent: post.body, postID: post.id)
            if let quote = post.quote { QuoteBlock(quote: quote, limit: 3, postID: post.id) { navigate(.post(post.quotedPost ?? post)) } }
            Button { navigate(.post(post)) } label: {
                HStack {
                    Label("\(post.reposts)", systemImage: "arrowshape.turn.up.right")
                    Spacer()
                    Label("\(post.comments)", systemImage: "bubble.right")
                    Spacer()
                    Label("\(post.likes)", systemImage: post.liked ? "heart.fill" : "heart").foregroundStyle(post.liked ? Color.pink : .secondary)
                }.font(.footnote).monospacedDigit().foregroundStyle(.secondary).padding(.top, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("查看微博互动")
        }.modifier(PostRowSurface(timeline: timeline))
        .contextMenu {
            ReadingButton(post: post)
            Button("本地收藏 / 取消收藏", systemImage: "bookmark") { client.bookmark(post) }
            ShareLink(item: post.permalink)
        }
    }
}

private struct PostRowSurface: ViewModifier {
    let timeline: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if timeline {
            content.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .background(CoboDesign.surface).listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
        } else { content.coboReadingCard() }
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
                    TimestampText(timestamp: timestamp, subtitle: subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }.buttonStyle(.plain)
    }

}

struct TimestampText: View {
    let timestamp: WeiboTime?
    var subtitle = ""
    var body: some View {
        if let timestamp, let date = timestamp.date, Date.now.timeIntervalSince(date) < 86400 {
            TimelineView(.periodic(from: min(date, .now), by: 60)) { _ in metadata(timestamp.label()) }
        } else { metadata(timestamp?.label() ?? "") }
    }
    @ViewBuilder private func metadata(_ time: String) -> some View {
        let text = [time, subtitle].filter { !$0.isEmpty }.joined(separator: " · ")
        if !text.isEmpty { Text(text) }
    }
}

struct QuoteBlock: View {
    let quote: PostBody, limit: Int?
    let postID: String
    var open: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("@" + quote.author.name).font(.subheadline.weight(.semibold))
            WeiboText(text: quote.text, runs: quote.runs, limit: limit, openPost: open).font(.subheadline)
            PostMedia(bodyContent: quote, postID: postID, quoted: true)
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
    let postID: String
    var quoted = false
    var body: some View {
        PhotoTiles(pictures: bodyContent.pictures)
        if let media = bodyContent.videoMedia { VideoPreviewCard(media: media, postID: postID, quoted: quoted) }
    }
}

struct PhotoTiles: View {
    let pictures: [Picture]
    @Environment(\.displayScale) private var scale
    @State private var selected: PhotoIndex?
    var body: some View {
        if !pictures.isEmpty {
            let columns = pictures.count == 1 ? 1 : [2, 4].contains(pictures.count) ? 2 : 3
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
    }
}

private struct VideoPreviewCard: View {
    private struct Clip: Identifiable { let id: URL }
    let media: VideoMedia, postID: String, quoted: Bool
    @Environment(Client.self) private var client
    @Environment(\.displayScale) private var scale
    @State private var poster: UIImage?
    @State private var refreshed: VideoMedia?
    @State private var playing: Clip?
    @State private var opening = false
    @State private var error: String?

    var body: some View {
        Button(action: open) {
            Rectangle().fill(Color(white: 0.16)).aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay { if let poster { Image(uiImage: poster).resizable().scaledToFill().clipped() } }
                    .overlay(alignment: .bottomLeading) {
                        if let title = media.title ?? refreshed?.title {
                            Text(title).font(.subheadline.weight(.medium)).lineLimit(2).padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .overlay { if opening { ProgressView().tint(.white) } else { Image(systemName: "play.fill").font(.title3).frame(width: 46, height: 46).background(.black.opacity(0.55), in: Circle()) } }
                    .foregroundStyle(.white).clipShape(RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(opening).accessibilityLabel("播放视频").accessibilityValue(media.title ?? refreshed?.title ?? "")
        .task(id: media) { await loadPoster() }
        .sheet(item: $playing) { MovieScreen(url: $0.id) }
        .alert("无法播放视频", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) { Button("知道了") {} } message: { Text(error ?? "") }
    }

    private func loadPoster() async {
        poster = nil; refreshed = nil
        if await displayFirstImage(media.posters) { return }
        do {
            try await Task.sleep(for: .milliseconds(200))
            let extra = try await client.api.videoMedia(for: postID, quoted: quoted)
            try Task.checkCancellation(); refreshed = extra
            _ = await displayFirstImage((extra?.posters ?? []).filter { !media.posters.contains($0) })
        } catch { return }
    }

    private func displayFirstImage(_ urls: [URL]) async -> Bool {
        for url in urls {
            guard !Task.isCancelled else { return false }
            if let image = try? await ImagePipeline.shared.image(url, pixels: Int(390 * scale)), !Task.isCancelled { poster = image; return true }
        }
        return false
    }

    private func open() {
        if let stream = refreshed?.stream ?? media.stream { playing = Clip(id: stream); return }
        guard !opening else { return }; opening = true
        Task {
            defer { opening = false }
            do {
                guard let stream = try await client.api.videoMedia(for: postID, quoted: quoted)?.stream else { throw ServiceError.rejected("微博暂未提供可播放的地址。") }
                playing = Clip(id: stream)
            } catch { self.error = error.localizedDescription }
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
