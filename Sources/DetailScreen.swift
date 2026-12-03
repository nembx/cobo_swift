import PhotosUI
import SwiftUI

private struct WriteSheet: Identifiable { let id = UUID(), action: Writing }

struct DetailScreen: View {
    private enum Activity: String, CaseIterable { case comments = "评论", reposts = "转发" }
    private struct ActivityRequest: Equatable {
        let activity: Activity
        let commentsRevision: Int
        let repostsID: ObjectIdentifier
    }
    let initial: Post
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    @State private var fresh: Post?
    @State private var notice: String?
    @State private var writeSheet: WriteSheet?
    @State private var order = CommentOrder.hot
    @State private var activity = Activity.comments
    @State private var commentsRevision = 0
    @State private var loadedCommentsRevision = -1
    @State private var comments = Pager<Reply>()
    @State private var reposts = Pager<Post>()
    @State private var busy = false
    private var post: Post {
        var value = fresh ?? initial
        if let changed = client.changedPosts[initial.id] {
            value.likes = changed.likes; value.liked = changed.liked; value.comments = changed.comments; value.reposts = changed.reposts
        }
        return value
    }

    var body: some View {
        List {
            VStack(alignment: .leading, spacing: 12) {
                AuthorLine(author: post.body.author, timestamp: post.created, subtitle: post.source)
                WeiboText(text: post.body.text, runs: post.body.runs).textSelection(.enabled)
                PostMedia(bodyContent: post.body, postID: post.id)
                if let quote = post.quote {
                    QuoteBlock(quote: quote, limit: nil, postID: post.id, open: post.quotedPost.map { original in { navigate(.post(original)) } })
                }
                if let count = post.editCount ?? initial.editCount, count > 0 {
                    NavigationLink(value: Route.editHistory(post.mid)) {
                        Label("已编辑 \(count) 次 · 查看编辑历史", systemImage: "clock.arrow.circlepath").font(.footnote)
                    }.buttonStyle(.borderless).accessibilityIdentifier("edit-history")
                }
                if let notice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                    Button("重新加载正文") { Task { await load() } }.buttonStyle(.borderless)
                }
            }.coboReadingCard()
            activityHeader
            if activity == .comments {
                PagedRows(pager: comments, empty: "还没有评论", fetch: fetchComments, retryWhenEmpty: false) { reply in
                    CommentLine(comment: reply, postAuthorID: post.body.author.id, openThread: { navigate(.thread(post, reply)) }) { write(.reply(post, reply)) }
                }
            } else {
                PagedRows(pager: reposts, empty: "还没有转发", fetch: fetchReposts) { PostRow(original: $0) }
            }
        }.listStyle(.plain).scrollContentBackground(.hidden).background(CoboDesign.canvas)
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .refreshable { await loadActivity() }
        .task(id: ActivityRequest(activity: activity, commentsRevision: commentsRevision, repostsID: ObjectIdentifier(reposts))) {
            if activity == .comments {
                guard loadedCommentsRevision != commentsRevision else { return }
                await comments.load(first: true, fetch: fetchComments)
                if !Task.isCancelled { loadedCommentsRevision = commentsRevision }
            } else if !reposts.started {
                await reposts.load(first: true, fetch: fetchReposts)
            }
        }
        .navigationTitle("微博正文").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu("更多操作", systemImage: "ellipsis.circle") {
                    ReadingButton(post: post); ShareLink(item: post.permalink)
                }.accessibilityIdentifier("detail-more")
            }
        }
        .task { client.opened(post); await load() }
        .sheet(item: $writeSheet) { item in
            Composer(action: item.action, onSent: {
                var updated = post
                if case .comment = item.action { updated.comments += 1; order = .time; commentsRevision += 1; activity = .comments }
                if case .repost = item.action { updated.reposts += 1; reposts = Pager(); activity = .reposts }
                if case .reply(_, let root) = item.action { client.replied(to: root, post: post) }
                else { client.changedPosts[updated.id] = updated }
            })
        }
    }

    private var activityHeader: some View {
        HStack(spacing: 18) {
            ForEach(Activity.allCases, id: \.self) { tab in
                Button { activity = tab } label: {
                    Text(tab.rawValue).font(.subheadline.weight(activity == tab ? .bold : .regular))
                        .foregroundStyle(activity == tab ? Color.primary : .secondary).frame(minWidth: 44, minHeight: 44)
                        .overlay(alignment: .bottom) { if activity == tab { Capsule().fill(.tint).frame(width: 22, height: 3) } }
                }.accessibilityAddTraits(activity == tab ? .isSelected : []).accessibilityIdentifier(tab == .comments ? "detail-comments" : "detail-reposts")
            }
            Spacer()
            if activity == .comments {
                Menu {
                    Picker("评论排序", selection: Binding(get: { order }, set: { if order != $0 { order = $0; commentsRevision += 1 } })) {
                        ForEach(CommentOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                } label: { HStack(spacing: 4) { Text(order.rawValue); Image(systemName: "chevron.down").font(.caption2) }.font(.footnote).foregroundStyle(.secondary).frame(minHeight: 44) }
                .accessibilityLabel("评论排序").accessibilityValue(order.rawValue)
            }
        }.buttonStyle(.plain).listRowBackground(CoboDesign.canvas).listRowSeparator(.hidden)
    }

    private var actionBar: some View {
        let saved = client.library.saved.contains { $0.id == post.id }
        return HStack(spacing: 0) {
            actionButton("转发微博", "arrowshape.turn.up.right", count: post.reposts) { write(.repost(post)) }
            actionButton("写评论", "bubble.right", count: post.comments) { write(.comment(post)) }
            actionButton(saved ? "取消本地收藏" : "本地收藏", saved ? "bookmark.fill" : "bookmark", active: saved) { client.bookmark(post) }
            actionButton(post.liked ? "取消点赞" : "点赞", post.liked ? "heart.fill" : "heart", count: post.likes, active: post.liked) { like() }.disabled(busy)
        }.padding(.horizontal, 8).padding(.vertical, 3).frame(maxWidth: 340).coboGlass(in: Capsule()).padding(.horizontal, 14).padding(.vertical, 4)
    }

    private func actionButton(_ title: String, _ symbol: String, count: Int? = nil, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: symbol).font(.body.weight(.medium))
                if let count { ViewThatFits { Text(count, format: .number.notation(.compactName)).font(.footnote.monospacedDigit()).fixedSize(); EmptyView() } }
            }.foregroundStyle(active ? Color.pink : .primary).frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(count.map(String.init) ?? "")
    }

    private func fetchComments(_ cursor: String?) async throws -> Page<Reply> { try await client.api.comments(post, order: order, cursor: cursor) }
    private func fetchReposts(_ cursor: String?) async throws -> Page<Post> { try await client.api.reposts(of: post, cursor: cursor) }
    private func loadActivity() async {
        if activity == .comments { await comments.load(first: true, fetch: fetchComments) }
        else { await reposts.load(first: true, fetch: fetchReposts) }
    }

    private func load() async {
        do { let value = try await client.api.detail(initial); try Task.checkCancellation(); fresh = value; notice = nil }
        catch { if !Task.isCancelled { notice = "正文更新失败，已保留列表内容。\n" + error.localizedDescription } }
    }

    private func write(_ action: Writing) {
        if client.signedIn { writeSheet = WriteSheet(action: action) } else { client.loginSheet = true }
    }

    private func like() {
        guard client.signedIn else { client.loginSheet = true; return }
        guard !busy else { return }; busy = true
        let value = post
        Task {
            defer { busy = false }
            do {
                try await client.api.like(value)
                var updated = post; updated.liked = !value.liked; updated.likes = max(0, value.likes + (value.liked ? -1 : 1))
                client.changedPosts[updated.id] = updated
            } catch { notice = error.localizedDescription }
        }
    }
}

struct EditHistoryScreen: View {
    let mid: String
    @Environment(Client.self) private var client

    var body: some View {
        PagedList(empty: "没有编辑记录", fetch: { try await client.api.editHistory(mid: mid, cursor: $0) }) {
            Text("最新版本在前").font(.footnote).foregroundStyle(.secondary)
        } row: { version in
            VStack(alignment: .leading, spacing: 8) {
                TimestampText(timestamp: version.date).font(.caption).foregroundStyle(.secondary)
                if let note = version.note { Text(note).foregroundStyle(.secondary) }
                else {
                    WeiboText(text: version.body.text, runs: version.body.runs).textSelection(.enabled)
                    PhotoTiles(pictures: version.body.pictures)
                }
            }.coboReadingCard()
        }.navigationTitle("编辑历史").navigationBarTitleDisplayMode(.inline)
    }
}

struct Composer: View {
    let action: Writing
    var onReply: ((Reply?) -> Void)? = nil
    var onSent: () -> Void = {}
    @Environment(Client.self) private var client
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var text = ""
    @State private var photos: [PhotosPickerItem] = []
    @State private var busy = false
    @State private var sent = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("正文") { TextEditor(text: $text).frame(minHeight: 160).accessibilityLabel("正文") }
                if action == .publish {
                    Section {
                        PhotosPicker(selection: $photos, maxSelectionCount: 9, selectionBehavior: .ordered, matching: .images) { Label("选择照片（\(photos.count)/9）", systemImage: "photo.on.rectangle") }
                    } footer: { Text("关闭时会在此设备保留文字草稿；照片不会存入草稿。") }
                }
                if let failure { Section { Text(failure).foregroundStyle(.red) } }
            }.disabled(busy)
            .navigationTitle(action.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() }
                    else { Button("发送") { send() }.disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && photos.isEmpty) }
                }
            }
        }.interactiveDismissDisabled(busy)
        .onAppear { if action == .publish { text = client.library.draft } }
        .onDisappear { if action == .publish && !sent { client.saveDraft(text) } }
        .onChange(of: phase) { _, state in if state == .background && action == .publish && !sent { client.saveDraft(text) } }
    }

    private func send() {
        guard !busy else { return }; busy = true; failure = nil
        Task {
            defer { busy = false }
            do {
                var attachments: [Data] = []
                for item in photos {
                    guard let original = try await item.loadTransferable(type: Data.self) else { throw ServiceError.rejected("无法读取所选照片。") }
                    attachments.append(try await ImagePipeline.shared.preparePhoto(original))
                }
                let reply = try await client.api.send(action, text: text, photos: attachments)
                sent = true; if action == .publish { client.saveDraft("") }; onReply?(reply); onSent(); dismiss()
            } catch { failure = error.localizedDescription }
        }
    }
}
