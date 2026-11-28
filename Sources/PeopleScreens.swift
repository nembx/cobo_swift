import SwiftUI

struct ProfileInfo {
    let author: Author, bio: String, friends: String, fans: String
    var following: Bool
}

enum PeopleSource: Hashable {
    case search(String), relations(String, followers: Bool)
    var title: String {
        switch self { case .search: "用户"; case .relations(_, let followers): followers ? "粉丝" : "关注的人" }
    }
}

struct ProfileHeader: View {
    let author: Author
    @Environment(Client.self) private var client
    @State private var info: ProfileInfo?
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                RemoteImage(url: info?.author.avatar ?? author.avatar, pixels: 180, symbol: "person.fill").frame(width: 56, height: 56).clipShape(Circle())
                Text(info?.author.name ?? author.name).font(.title3.bold())
            }
            if let info {
                if !info.bio.isEmpty { Text(info.bio).font(.callout) }
                HStack {
                    NavigationLink("关注 \(info.friends)", value: Route.people(.relations(author.id, followers: false)))
                    NavigationLink("粉丝 \(info.fans)", value: Route.people(.relations(author.id, followers: true)))
                    if author.id != client.uid && !client.demo { Button(info.following ? "取消关注" : "关注博主") { changeFollow() }.disabled(busy) }
                }.font(.subheadline).buttonStyle(.bordered)
            }
            if let error { Text(error).font(.caption); Button("重新加载资料") { Task { await load() } }.buttonStyle(.borderless) }
        }.padding(.vertical, 6).task { await load() }
    }
    private func load() async {
        do { info = try await client.api.profile(author); error = nil }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
    private func changeFollow() {
        guard client.signedIn else { client.loginSheet = true; return }
        guard let info, !busy else { return }; busy = true
        Task {
            defer { busy = false }
            do { try await client.api.follow(author.id, enabled: !info.following); self.info?.following.toggle(); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct PeopleScreen: View {
    let source: PeopleSource
    @Environment(Client.self) private var client
    var body: some View {
        PagedList(empty: "没有找到用户", fetch: { try await client.api.people(source, ownUID: client.uid, cursor: $0) }) { EmptyView() } row: { author in AuthorLine(author: author, subtitle: "UID \(author.id)") }
    }
}

struct SearchScreen: View {
    let term: String
    @State private var people = false
    var body: some View {
        VStack {
            Picker("搜索范围", selection: $people) { Text("微博").tag(false); Text("用户").tag(true) }.pickerStyle(.segmented).padding(.horizontal)
            if people { PeopleScreen(source: .search(term)) } else { FeedScreen(feed: .search(term)) }
        }.navigationTitle(term).navigationBarTitleDisplayMode(.inline)
    }
}
