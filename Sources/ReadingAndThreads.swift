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

struct CommentLine<Actions: View>: View {
    let comment: Reply
    @ViewBuilder let actions: () -> Actions
    @Environment(Client.self) private var client
    @State private var error: String?

    var body: some View {
        let reaction = client.commentLikes[comment.id] ?? (liked: comment.liked, count: comment.likes)
        VStack(alignment: .leading, spacing: 6) {
            AuthorLine(author: comment.author, subtitle: comment.date); Text(comment.text).textSelection(.enabled)
            HStack {
                actions(); Spacer()
                Button {
                    Task { do { try await client.likeComment(comment); error = nil } catch { self.error = error.localizedDescription } }
                } label: { Label("\(reaction.count)", systemImage: reaction.liked ? "heart.fill" : "heart") }
                .accessibilityLabel(reaction.liked ? "取消评论点赞" : "点赞评论").disabled(client.pendingLikes.contains(comment.id))
            }.buttonStyle(.borderless).font(.subheadline)
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
        }.padding(.vertical, 4)
    }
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
            CommentLine(comment: root) { Button("回复楼主") { reply(to: root) } }
            Text("全部回复").font(.headline)
        } row: { child in
            CommentLine(comment: child) { Button("回复 @" + child.author.name) { reply(to: child) } }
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

struct RepostList: View {
    let post: Post
    @Environment(Client.self) private var client
    var body: some View {
        PagedList(empty: "还没有转发", fetch: { try await client.api.reposts(of: post, cursor: $0) }) { EmptyView() } row: { PostRow(original: $0) }
            .navigationTitle("转发列表").navigationBarTitleDisplayMode(.inline)
    }
}
