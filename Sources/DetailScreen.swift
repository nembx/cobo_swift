import PhotosUI
import SwiftUI

private struct WriteSheet: Identifiable { let id = UUID(), action: Writing }

struct DetailScreen: View {
    let initial: Post
    @Environment(Client.self) private var client
    @State private var fresh: Post?
    @State private var notice: String?
    @State private var writeSheet: WriteSheet?
    @State private var order = CommentOrder.hot
    @State private var refreshID = UUID()
    @State private var busy = false
    private var post: Post { client.changedPosts[initial.id] ?? fresh ?? initial }

    var body: some View {
        PagedList(empty: "还没有评论", fetch: { try await client.api.comments(post, order: order, cursor: $0) }) {
            VStack(alignment: .leading, spacing: 12) {
                AuthorLine(author: post.body.author, subtitle: [post.created, post.source].filter { !$0.isEmpty }.joined(separator: " · "))
                Text(post.body.detailText).textSelection(.enabled)
                PostMedia(bodyContent: post.body)
                if let quote = post.quote { QuoteText(quote: quote, limit: nil); PostMedia(bodyContent: quote) }
                HStack {
                    Button { write(.repost(post)) } label: { Label("\(post.reposts)", systemImage: "arrowshape.turn.up.right") }.accessibilityLabel("转发微博")
                    Spacer()
                    Button { write(.comment(post)) } label: { Label("\(post.comments)", systemImage: "bubble.right") }.accessibilityLabel("写评论")
                    Spacer()
                    Button { like() } label: { Label("\(post.likes)", systemImage: post.liked ? "heart.fill" : "heart") }.accessibilityLabel(post.liked ? "取消点赞" : "点赞").disabled(busy)
                }.buttonStyle(.borderless).font(.subheadline.weight(.semibold)).padding(.horizontal, 18).frame(minHeight: 44).coboGlass(in: Capsule())
                HStack {
                    NavigationLink(value: Route.reposts(post)) { Label("转发列表", systemImage: "list.bullet") }
                    Spacer(); ReadingButton(post: post)
                }.buttonStyle(.borderless).font(.subheadline)
                if let notice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                    Button("重新加载正文") { Task { await load() } }.buttonStyle(.borderless)
                }
            }.coboReadingCard()
            Picker("评论排序", selection: $order) { ForEach(CommentOrder.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
        } row: { reply in
            CommentLine(comment: reply) {
                let count = max(reply.replyCount, client.threadCounts[reply.id] ?? 0)
                NavigationLink(value: Route.thread(post, reply)) { Text(count > 0 ? "查看 \(count) 条回复" : "回复评论") }
                    .accessibilityIdentifier("open-thread-" + reply.id)
            }
        }.id("\(order.rawValue)-\(refreshID)")
        .navigationTitle("微博正文").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                let saved = client.library.saved.contains { $0.id == initial.id }
                Button(saved ? "取消本地收藏" : "本地收藏", systemImage: saved ? "bookmark.fill" : "bookmark") { client.bookmark(post) }
                ShareLink(item: post.permalink)
            }
        }
        .task { client.opened(post); await load() }
        .sheet(item: $writeSheet) { item in
            Composer(action: item.action, onSent: {
                var updated = post
                if case .comment = item.action { updated.comments += 1; order = .time }
                if case .repost = item.action { updated.reposts += 1 }
                client.changedPosts[updated.id] = updated; refreshID = UUID()
            })
        }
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
