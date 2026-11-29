import SwiftUI

struct ReadingButton: View {
    let post: Post
    @Environment(Client.self) private var client
    var body: some View {
        let added = client.library.readLater.contains { $0.id == post.id }
        Button(added ? "移出稍后再看" : "加入稍后再看", systemImage: added ? "checkmark.circle" : "text.badge.plus") { client.toggleReading(post) }
    }
}

struct ReadLaterScreen: View {
    enum Filter: String, CaseIterable { case all = "全部", unread = "未读", read = "已读" }
    @Environment(Client.self) private var client
    @State private var filter = Filter.all
    @State private var query = ""

    var body: some View {
        let items = client.library.readLater.filter { $0.matches(query) && (filter == .all || $0.read == (filter == .read)) }
        List {
            Picker("阅读状态", selection: $filter) { ForEach(Filter.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
            if items.isEmpty { ContentUnavailableView("没有符合条件的微博", systemImage: "text.badge.plus", description: Text("可从微博正文或卡片长按菜单加入稍后再看。")) }
            ForEach(items) { entry in
                NavigationLink(value: Route.readingPost(entry.post)) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack { Text(entry.post.body.author.name).font(.headline); Spacer(); Text(entry.read ? "已读" : "未读").font(.caption).foregroundStyle(.secondary) }
                        Text(entry.post.body.text.nonempty ?? entry.post.quote?.text ?? "查看微博").lineLimit(3)
                    }
                }.accessibilityIdentifier("reading-" + entry.id)
                .swipeActions(edge: .leading) { Button(entry.read ? "标为未读" : "标为已读") { client.setRead(entry.id, to: !entry.read) } }
                .swipeActions { Button("移除", role: .destructive) { client.toggleReading(entry.post) } }
            }
        }.navigationTitle("稍后再看").searchable(text: $query, prompt: "搜索作者、正文或转发内容")
    }
}

struct CommentLine: View {
    let comment: Reply
    let postAuthorID: String
    var openThread: (() -> Void)? = nil
    let reply: () -> Void
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    @State private var error: String?

    var body: some View {
        let reaction = client.commentLikes[comment.id] ?? (liked: comment.liked, count: comment.likes)
        let count = max(comment.replyCount, client.threadCounts[comment.id] ?? 0)
        HStack(alignment: .top, spacing: 10) {
            Button(action: openAuthor) {
                RemoteImage(url: comment.author.avatar, pixels: 112, symbol: "person.fill").frame(width: 34, height: 34).clipShape(Circle())
            }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Button(action: openAuthor) {
                    HStack(spacing: 5) {
                        Text(comment.author.name).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        if !postAuthorID.isEmpty && comment.author.id == postAuthorID {
                            Text("博主").font(.caption2.weight(.medium)).foregroundStyle(.orange).padding(.horizontal, 4).padding(.vertical, 1)
                                .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                }
                WeiboText(text: comment.text, runs: comment.runs).font(.body).lineSpacing(2).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 10) {
                    TimestampText(timestamp: comment.date).foregroundStyle(.secondary)
                    Button("回复", action: reply).accessibilityLabel("回复 @" + comment.author.name).accessibilityIdentifier("reply-" + comment.id)
                    Spacer(minLength: 4)
                    Button {
                        Task { do { try await client.likeComment(comment); error = nil } catch { self.error = error.localizedDescription } }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: reaction.liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                            if reaction.count > 0 { Text(reaction.count, format: .number.notation(.compactName)).monospacedDigit() }
                        }.frame(minWidth: 44, minHeight: 30, alignment: .trailing).contentShape(Rectangle())
                    }.foregroundStyle(reaction.liked ? Color.accentColor : .secondary)
                    .accessibilityLabel(reaction.liked ? "取消评论点赞" : "点赞评论").accessibilityValue(String(reaction.count)).disabled(client.pendingLikes.contains(comment.id))
                }.font(.footnote).foregroundStyle(.secondary)
                if let openThread, count > 0 {
                    Button(action: openThread) {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(comment.preview.prefix(2)) { child in
                                (Text(child.author.name + "：").fontWeight(.medium) + Text(child.text)).lineLimit(2)
                            }
                            HStack(spacing: 3) { Text("查看 \(count) 条回复"); Image(systemName: "chevron.right").font(.caption2) }.foregroundStyle(.tint)
                        }.font(.footnote).frame(maxWidth: .infinity, alignment: .leading).padding(9)
                            .background(CoboDesign.canvas, in: RoundedRectangle(cornerRadius: 7))
                    }.accessibilityIdentifier("open-thread-" + comment.id)
                }
                if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            }
        }.buttonStyle(.plain).padding(.vertical, 12)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)).listRowBackground(CoboDesign.surface)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 44 }.listRowSeparator(.hidden, edges: .top)
    }

    private func openAuthor() { if !comment.author.id.isEmpty { navigate(.author(comment.author)) } }
}

struct CommentThread: View {
    let post: Post, root: Reply
    @Environment(Client.self) private var client
    @State private var target: Reply?
    @State private var posted: [Reply] = []
    @State private var refresh = UUID()

    var body: some View {
        PagedList(empty: "暂无楼中楼回复", fetch: { cursor in
            let page = try await client.api.replies(to: root, cursor: cursor)
            return Page(items: (cursor == nil ? posted : []) + page.items, next: page.next)
        }) {
            CommentLine(comment: root, postAuthorID: post.body.author.id) { reply(to: root) }
            Text("全部回复").font(.subheadline.bold()).listRowBackground(CoboDesign.canvas).listRowSeparator(.hidden)
        } row: { child in
            CommentLine(comment: child, postAuthorID: post.body.author.id) { reply(to: child) }
        }.id(refresh).navigationTitle("楼中楼").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $target) { child in
            Composer(action: .reply(post, child), onReply: { reply in
                if let reply { posted.insert(reply, at: 0) }; client.replied(to: root, post: post); refresh = UUID()
            })
        }
    }

    private func reply(to comment: Reply) {
        if client.signedIn { target = comment } else { client.loginSheet = true }
    }
}
