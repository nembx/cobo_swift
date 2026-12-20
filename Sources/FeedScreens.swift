import SwiftUI

private enum TimelineAnchor: Hashable, Sendable { case top, viewport }

@MainActor
private final class TimelineReadingTracker {
    var activeChannel: Feed = .recommended
    var browsedChannel: Feed?
    var lastRecordedID: String?
    var lastChannelSwitch: ContinuousClock.Instant?

    func markInteracting(in channel: Feed) {
        if browsedChannel != channel { browsedChannel = channel }
    }

    func reset(for channel: Feed) {
        activeChannel = channel
        browsedChannel = nil
        lastRecordedID = nil
        lastChannelSwitch = .now
    }

    func record(_ post: Post, in channel: Feed, client: Client) {
        guard activeChannel == channel, browsedChannel == channel, lastRecordedID != post.id else { return }
        lastRecordedID = post.id
        client.rememberTimelinePosition(post, in: channel)
    }
}

private struct LegacyFeedTopOverlay: View {
    let state: HomeOverlayState
    let action: () -> Void

    var body: some View {
        if state.feedScrolled {
            FeedTopButton(action: action)
                .padding(.trailing, 16).padding(.bottom, 10)
        }
    }
}

struct HomeScreen: View {
    @Environment(Client.self) private var client
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var feed = Feed.recommended
    @State private var compose = false
    let foregroundReload: Int
    let manualRefresh: Int
    let dockScroll: HomeDockScroll
    let dockMinimizes: Bool
    let overlayState: HomeOverlayState
    @Binding var topRequest: Int
    @State private var recommendedPager = Pager<Post>()
    @State private var followingPager = Pager<Post>()
    @State private var recommendedForegroundReload = 0
    @State private var followingForegroundReload = 0
    @State private var recommendedManualReload = 0
    @State private var followingManualReload = 0
    @State private var offeredPosition: TimelinePosition?
    @State private var resumeRequest: TimelinePosition?
    @State private var loadedPosition = false
    @State private var readingTracker = TimelineReadingTracker()

    private func reloadActiveChannel(manual: Bool) {
        if manual {
            if feed == .recommended { recommendedManualReload += 1 } else { followingManualReload += 1 }
        } else {
            if feed == .recommended { recommendedForegroundReload += 1 } else { followingForegroundReload += 1 }
        }
    }

    var body: some View {
        let channel = feed
        let channelPager = channel == .recommended ? recommendedPager : followingPager
        let channelForegroundReload = channel == .recommended ? recommendedForegroundReload : followingForegroundReload
        let channelManualReload = channel == .recommended ? recommendedManualReload : followingManualReload
        let tracker = readingTracker
        let timeline = FeedScreen(
            feed: channel,
            externalPager: channelPager,
            topRequest: topRequest,
            reloadRequest: channelForegroundReload,
            manualReloadRequest: channelManualReload,
            overlayState: overlayState,
            isActiveChannel: { tracker.activeChannel == channel },
            resume: $resumeRequest,
            onReading: { post in
                tracker.record(post, in: channel, client: client)
            }
        ).id(channel).environment(\.defaultMinListRowHeight, 1)
        Group {
            if #available(iOS 18, *) {
                timeline.onScrollPhaseChange { _, phase in
                    if phase == .interacting { tracker.markInteracting(in: channel) }
                    if dockMinimizes {
                        dockScroll.isDragging = phase == .interacting
                        if phase == .idle { dockScroll.finishScrolling() }
                    }
                }.onScrollGeometryChange(for: CGFloat.self) { geometry in
                    let insets = geometry.contentInsets
                    let maximum = max(0, geometry.contentSize.height + insets.top + insets.bottom - geometry.containerSize.height)
                    return min(maximum, max(0, geometry.contentOffset.y + insets.top))
                } action: { oldOffset, offset in
                    if dockMinimizes { dockScroll.update(from: oldOffset, to: offset) }
                }
            } else {
                timeline.simultaneousGesture(DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        if abs(value.translation.height) > abs(value.translation.width) { tracker.markInteracting(in: channel) }
                    })
            }
        }
        .onAppear {
            readingTracker.activeChannel = feed
            guard !loadedPosition else { return }
            loadedPosition = true
            offeredPosition = client.lastTimelinePosition()
        }
        .onChange(of: foregroundReload) { _, _ in
            reloadActiveChannel(manual: false)
        }
        .onChange(of: manualRefresh) { _, _ in
            reloadActiveChannel(manual: true)
        }
        .onChange(of: feed) {
            readingTracker.reset(for: feed)
            if overlayState.feedScrolled { overlayState.feedScrolled = false }
            dockScroll.reset()
            if resumeRequest?.feed != feed { resumeRequest = nil }
        }
        .onChange(of: dockMinimizes) { dockScroll.reset() }
        .navigationTitle("微博").navigationBarTitleDisplayMode(.inline)
        .overlay(alignment: .bottomTrailing) {
            if ProcessInfo.processInfo.arguments.contains("-measure-scroll") { ScrollProbe().frame(width: 2, height: 2) }
            if !dockMinimizes {
                LegacyFeedTopOverlay(state: overlayState) { topRequest += 1 }
            }
        }
        .toolbar {
            if let offeredPosition, let previousFeed = offeredPosition.feed, client.library.timelineFilters.allows(offeredPosition.post) {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        self.offeredPosition = nil
                        resumeRequest = offeredPosition
                        feed = previousFeed
                    } label: { Label("继续上次浏览", systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly) }
                    .accessibilityIdentifier("resume-timeline")
                }
            }
            if #available(iOS 26, *), !typeSize.isAccessibilitySize {
                ToolbarItem(placement: .principal) { channelPicker }
                    .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) { channelPicker }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                NavigationLink(value: Route.discover) { Label("搜索与发现", systemImage: "magnifyingglass") }
                Button("发微博", systemImage: "plus") {
                    if client.signedIn { compose = true } else { client.loginSheet = true }
                }.accessibilityIdentifier("home-publish")
            }
        }
        .sheet(isPresented: $compose) { Composer(action: .publish) }
    }

    private var channels: some View {
        Picker("时间线", selection: $feed) { ForEach([Feed.recommended, .following], id: \.self) { Text($0.title).tag($0) } }
    }

    @ViewBuilder private var channelPicker: some View {
        if typeSize.isAccessibilitySize { channels.pickerStyle(.menu) }
        else {
            channels.pickerStyle(.segmented).frame(width: 192)
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { value in
                    let tapped: Feed = value.location.x < 96 ? .recommended : .following
                    guard tapped == feed else { return }
                    if let lastSwitch = readingTracker.lastChannelSwitch, lastSwitch.duration(to: .now) < .milliseconds(400) { return }
                    reloadActiveChannel(manual: true)
                })
        }
    }
}

@Observable final class HomeDockScroll {
    @ObservationIgnored var isDragging = false
    @ObservationIgnored private(set) var isMinimized = false
    private(set) var keepsDockExpanded = false
    @ObservationIgnored private var turningPoint: CGFloat?

    func reset() {
        isDragging = false
        if isMinimized { isMinimized = false }
        finishScrolling()
        turningPoint = nil
    }

    func finishScrolling() {
        if keepsDockExpanded { keepsDockExpanded = false }
    }

    func update(from previousOffset: CGFloat, to offset: CGFloat) {
        if offset == 0 {
            if isMinimized {
                isMinimized = false
                keepsDockExpanded = true
            }
            turningPoint = nil
        } else if !isDragging {
            turningPoint = offset
        } else if isMinimized {
            let peak = max(turningPoint ?? previousOffset, offset)
            if peak - offset >= 16 {
                isMinimized = false
                keepsDockExpanded = true
            }
            turningPoint = isMinimized ? peak : offset
        } else {
            let low = min(turningPoint ?? previousOffset, offset)
            if offset - low >= 16 { isMinimized = true }
            turningPoint = isMinimized ? offset : low
        }
    }
}

struct FeedTopButton: View {
    var diameter: CGFloat = 46
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.up.to.line").font(.system(size: 18, weight: .semibold))
                .frame(width: diameter, height: diameter).contentShape(Circle())
                .coboGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain).accessibilityLabel("回到顶部").accessibilityHint("滚动到时间线顶部")
        .accessibilityIdentifier("scroll-to-top")
    }
}

struct FeedScreen: View {
    let feed: Feed
    var externalPager: Pager<Post>? = nil
    var topRequest = 0
    var reloadRequest = 0
    var manualReloadRequest = 0
    var overlayState: HomeOverlayState? = nil
    var isActiveChannel: (() -> Bool)? = nil
    var resume: Binding<TimelinePosition?> = .constant(nil)
    var onReading: ((Post) -> Void)?
    @State private var profile: ProfileInfo?
    @State private var localPager = Pager<Post>()
    @State private var resumeJump: String?
    @State private var resuming = false
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var pager: Pager<Post> { externalPager ?? localPager }

    private func setFeedScrolled(_ scrolled: Bool) {
        guard let overlayState else { return }
        if let isActiveChannel, !isActiveChannel() { return }
        if overlayState.feedScrolled != scrolled { overlayState.feedScrolled = scrolled }
    }

    var body: some View {
        if feed.needsAccount && !client.signedIn { LoginPrompt() }
        else {
            ScrollViewReader { proxy in
                timeline
                    .onChange(of: topRequest) { _, _ in
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.28)) {
                            proxy.scrollTo(TimelineAnchor.top, anchor: .top)
                        }
                    }
                    .onChange(of: manualReloadRequest) { _, _ in
                        proxy.scrollTo(TimelineAnchor.top, anchor: .top)
                        setFeedScrolled(false)
                    }
                    .onChange(of: resumeJump) { _, id in
                        if let id { proxy.scrollTo(id, anchor: .top); resumeJump = nil }
                    }
                    .task(id: readyPosition?.post.id) {
                        if let position = readyPosition { await resumeTimeline(at: position) }
                    }
            }
        }
    }

    private var readyPosition: TimelinePosition? {
        guard pager.started, !pager.loading || resuming, resume.wrappedValue?.feed == feed else { return nil }
        return resume.wrappedValue
    }

    private func resumeTimeline(at position: TimelinePosition) async {
        resuming = true
        defer { resuming = false }
        let id = position.post.id
        for _ in 0..<3 {
            guard !Task.isCancelled, !pager.loading, pager.error == nil, pager.cursor != nil,
                  !pager.items.contains(where: { $0.id == id }) else { break }
            await pager.load(first: false) { try await client.timeline(feed, cursor: $0) }
        }
        guard !Task.isCancelled, resume.wrappedValue == position else { return }
        resume.wrappedValue = nil
        let filters = client.library.timelineFilters
        if let loaded = pager.items.first(where: { $0.id == id }) {
            if filters.allows(loaded) { resumeJump = id }
        } else if filters.allows(position.post) {
            navigate(.post(position.post))
        }
    }

    @ViewBuilder private var timeline: some View {
        let filters = onReading.map { _ in client.library.timelineFilters }
        let isVisible: ((Post) -> Bool)? = filters.flatMap { $0.isEmpty ? nil : $0.allows }
        let list = PagedList(empty: "没有找到微博", restore: { await client.cachedFeed(feed) },
                         isVisible: isVisible, pager: pager, reloadRequest: reloadRequest,
                         manualReloadRequest: manualReloadRequest, fetch: { try await client.timeline(feed, cursor: $0) }) {
            if overlayState != nil {
                Color.clear.frame(height: 1).listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    .listRowSeparator(.hidden).accessibilityHidden(true).id(TimelineAnchor.top)
                    .onAppear { if #unavailable(iOS 18) { setFeedScrolled(false) } }
                    .onDisappear { if #unavailable(iOS 18) { setFeedScrolled(true) } }
            }
            if case .user(let author) = feed {
                ProfileHeader(author: author, info: $profile).listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                    .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        } row: { post in
            PostRow(original: post, timelineActions: onReading != nil, onReading: onReading)
        }.coordinateSpace(.named(TimelineAnchor.viewport)).accessibilityIdentifier("post-list")
        if #available(iOS 18, *), overlayState != nil {
            list.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 36
            } action: { _, scrolled in
                setFeedScrolled(scrolled)
            }
        } else {
            list
        }
    }
}

struct PostRow: View {
    let original: Post
    var timelineActions = false
    var onReading: ((Post) -> Void)? = nil
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    @State private var addKeyword = false
    @State private var keyword = ""
    var body: some View {
        let post = client.changedPosts[original.id] ?? original
        let card = VStack(alignment: .leading, spacing: 11) {
            AuthorLine(author: post.body.author, timestamp: post.created, subtitle: post.source)
            WeiboText(text: post.body.text, runs: post.body.runs, limit: 6, openPost: { navigate(.post(post)) })
                .lineSpacing(3).accessibilityIdentifier("open-post-" + post.id)
            PostMedia(bodyContent: post.body, postID: post.id)
            if let quote = post.quote { QuoteBlock(quote: quote, limit: 3, postID: post.id) { navigate(.post(post.quotedPost ?? post)) } }
            VStack(spacing: 6) {
                Divider()
                Button { navigate(.post(post)) } label: {
                    HStack(spacing: 0) {
                        metric("arrowshape.turn.up.right", post.reposts)
                        metric("bubble.right", post.comments)
                        metric(post.liked ? "heart.fill" : "heart", post.likes).foregroundStyle(post.liked ? Color.pink : .secondary)
                    }.foregroundStyle(.secondary).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("查看微博互动")
                    .accessibilityValue("\(post.reposts) 次转发，\(post.comments) 条评论，\(post.likes) 个赞")
            }
        }.coboCardSurface()

        Group {
            if let onReading {
                card.onGeometryChange(for: Bool.self) { geometry in
                    let rect = geometry.frame(in: .named(TimelineAnchor.viewport))
                    return rect.minY <= 44 && rect.maxY > 44
                } action: { atTop in
                    if atTop { onReading(post) }
                }
            } else {
                card
            }
        }
        .contextMenu {
            ReadingButton(post: post)
            Button("本地收藏 / 取消收藏", systemImage: "bookmark") { client.bookmark(post) }
            ShareLink(item: post.permalink)
            if timelineActions {
                Button("隐藏这条微博", systemImage: "eye.slash") {
                    client.updateTimelineFilters { $0.posts[post.id] = String(post.body.text.prefix(60)).nonempty ?? post.body.author.name }
                }
                if !post.body.author.id.isEmpty {
                    Button("屏蔽作者", systemImage: "person.crop.circle.badge.minus") {
                        client.updateTimelineFilters { $0.authors[post.body.author.id] = post.body.author.name }
                    }
                }
                Button("屏蔽关键词", systemImage: "text.badge.minus") { keyword = ""; addKeyword = true }
            }
        }
        .alert("屏蔽关键词", isPresented: $addKeyword) {
            TextField("关键词", text: $keyword)
            Button("屏蔽") { client.updateTimelineFilters { $0.addKeyword(keyword) } }
            Button("取消", role: .cancel) {}
        }
        .coboCardRow()
    }

    private func metric(_ icon: String, _ count: Int) -> some View {
        HStack(spacing: 5) { Image(systemName: icon); Text(count.formatted()).monospacedDigit() }
            .font(.footnote.weight(.medium)).frame(maxWidth: .infinity, minHeight: 24)
    }
}

struct AuthorLine: View {
    let author: Author
    var timestamp: WeiboTime? = nil, subtitle = ""
    @Environment(\.navigate) private var navigate
    var body: some View {
        Button { if !author.id.isEmpty { navigate(.author(author)) } } label: {
            HStack(spacing: 10) {
                avatar.frame(width: 38, height: 38).clipShape(Circle()).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(author.name).font(.subheadline.weight(.semibold))
                    TimestampText(timestamp: timestamp, subtitle: subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }.buttonStyle(.plain)
    }

    @ViewBuilder private var avatar: some View {
        if let url = author.avatar {
            RemoteImage(url: url, pixels: 120, symbol: "person.fill")
        } else {
            let colors: [Color] = [.indigo, .teal, .orange, .blue, .purple]
            let seed = author.name.unicodeScalars.first.map { Int($0.value) } ?? 0
            let color = colors[seed % colors.count]
            ZStack { color.opacity(0.13); Text(author.name.prefix(1)).font(.headline).foregroundStyle(color) }
        }
    }
}

struct TimestampText: View {
    private static let minuteAnchor = Date(
        timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate / 60).rounded(.down) * 60
    )
    let timestamp: WeiboTime?
    var subtitle = ""
    var body: some View {
        if let timestamp, let date = timestamp.date, Date.now.timeIntervalSince(date) < 86400 {
            TimelineView(.periodic(from: Self.minuteAnchor, by: 60)) { context in
                metadata(timestamp.label(at: context.date))
            }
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
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let outline = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            Label("@" + quote.author.name, systemImage: "arrowshape.turn.up.left.fill").font(.footnote.weight(.semibold))
            WeiboText(text: quote.text, runs: quote.runs, limit: limit, openPost: open).font(.subheadline)
            PostMedia(bodyContent: quote, postID: postID, quoted: true)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(colorScheme == .dark ? Color(uiColor: .tertiarySystemGroupedBackground) : CoboDesign.canvas, in: outline)
            .overlay {
                outline.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06),
                    lineWidth: 0.5
                )
                .allowsHitTesting(false)
            }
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
            let pixels = Int((columns == 1 ? 320 : 150) * scale)
            PostPhotoGrid(columns: columns) {
                ForEach(pictures.indices, id: \.self) { index in
                    Button { selected = PhotoIndex(id: index) } label: {
                        RemoteImage(url: pictures[index].thumbnail, pixels: pixels)
                            .allowsHitTesting(false)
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

    private var posterPixels: Int { Int(390 * scale) }

    private var cachedPoster: UIImage? {
        for url in media.posters {
            if let image = ImagePipeline.shared.cached(url: url, pixels: posterPixels) { return image }
        }
        return nil
    }

    var body: some View {
        let displayPoster = poster ?? cachedPoster
        Button(action: open) {
            Rectangle().fill(Color(white: 0.16)).aspectRatio(16.0 / 9, contentMode: .fit)
                    .overlay { if let displayPoster { Image(uiImage: displayPoster).resizable().scaledToFill().clipped() } }
                    .overlay(alignment: .bottomLeading) {
                        if let title = media.title ?? refreshed?.title {
                            Text(title).font(.subheadline.weight(.medium)).lineLimit(2).padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading).background(LinearGradient(colors: [.clear, .black.opacity(0.78)], startPoint: .top, endPoint: .bottom))
                        }
                    }
                    .overlay { if opening { ProgressView().tint(.white) } else { Image(systemName: "play.fill").font(.title3).frame(width: 46, height: 46).background(.black.opacity(0.55), in: Circle()) } }
                    .foregroundStyle(.white).clipShape(RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(opening).accessibilityLabel("播放视频").accessibilityValue(media.title ?? refreshed?.title ?? "")
        .background {
            if displayPoster == nil {
                Color.clear.task(id: media) { await loadPoster() }
            }
        }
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
        let pixels = posterPixels
        for url in urls {
            guard !Task.isCancelled else { return false }
            if let image = try? await ImagePipeline.shared.image(url, pixels: pixels), !Task.isCancelled { poster = image; return true }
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
    @FocusState private var searchFocused: Bool
    @State private var text = ""

    var body: some View {
        VStack(spacing: 0) {
            searchBar
            trends
        }
        .background(CoboDesign.canvas)
        .navigationTitle("发现").navigationBarTitleDisplayMode(.inline)
    }

    private var searchBar: some View {
        let canDismiss = searchFocused || !text.isEmpty
        let closeIcon = Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        return HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("搜索微博或话题", text: $text)
                .focused($searchFocused).submitLabel(.search).onSubmit(submit)
                .accessibilityIdentifier("discover-search")
            if canDismiss {
                Button {
                    text = ""
                    searchFocused = false
                } label: {
                    closeIcon
                }
                .buttonStyle(.plain).accessibilityLabel("关闭搜索").accessibilityIdentifier("discover-close-search")
            } else {
                closeIcon.hidden().accessibilityHidden(true)
            }
        }
        .padding(.leading, 12).padding(.vertical, 2)
        .background(CoboDesign.surface, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 12).padding(.vertical, 6)
    }

    private var trends: some View {
        PagedList(empty: "暂无热搜", fetch: { _ in
            let terms = try await client.api.trends(); return Page(items: terms.enumerated().map { Trend(rank: $0.offset + 1, id: $0.element) }, next: nil)
        }) { Label("实时热搜", systemImage: "flame.fill").font(.headline).padding(.vertical, 4).listRowBackground(Color.clear).listRowSeparator(.hidden) } row: { item in
            Button { openSearch(item.id) } label: {
                HStack(spacing: 12) {
                    Text("\(item.rank)").font(.headline.monospacedDigit()).foregroundStyle(item.rank <= 3 ? Color.orange : .secondary).frame(minWidth: 26)
                    Text(item.id); Spacer(); Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).coboReadingCard()
        }
    }

    private func submit() {
        guard let term = text.trimmingCharacters(in: .whitespacesAndNewlines).nonempty else { return }
        openSearch(term)
    }

    private func openSearch(_ term: String) {
        searchFocused = false
        navigate(.search(term))
    }

    private struct Trend: Identifiable { let rank: Int, id: String }
}
