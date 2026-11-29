import SwiftUI

enum PeopleSource: Hashable {
    case search(String), relations(String, followers: Bool)
    var title: String {
        switch self { case .search: "用户"; case .relations(_, let followers): followers ? "粉丝" : "关注的人" }
    }
}

struct ProfileHeader: View {
    let author: Author
    @Binding var info: ProfileInfo?
    var opensTimeline = false
    @Environment(Client.self) private var client
    @Environment(\.navigate) private var navigate
    @State private var error: String?
    @State private var busy = false
    @State private var reloadID = UUID()
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                RemoteImage(url: info?.author.avatar ?? author.avatar, pixels: 200, symbol: "person.fill").frame(width: 64, height: 64).clipShape(Circle()).overlay { Circle().strokeBorder(.white.opacity(0.65), lineWidth: 2) }
                VStack(alignment: .leading, spacing: 5) {
                    Text(info?.author.name ?? author.name).font(.title3.bold())
                    Text("UID · \(author.id)").font(.caption.monospacedDigit())
                }
            }.foregroundStyle(.white).padding(18).frame(maxWidth: .infinity, minHeight: 112, alignment: .bottomLeading)
            .background {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.21, green: 0.37, blue: 0.42), Color(red: 0.16, green: 0.20, blue: 0.31)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    if let cover = info?.cover { RemoteImage(url: cover, pixels: 1000).accessibilityHidden(true) }
                    LinearGradient(colors: [.black.opacity(0.14), .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                }.clipped()
            }
            VStack(alignment: .leading, spacing: 12) {
                if let info {
                    if !info.bio.isEmpty { Text(info.bio).font(.subheadline).foregroundStyle(.secondary) }
                    HStack(spacing: 12) {
                        if opensTimeline { Button { navigate(.author(info.author)) } label: { stat("微博", info.posts) } }
                        else { stat("微博", info.posts) }
                        Button { navigate(.people(.relations(author.id, followers: false))) } label: { stat("关注", info.friends) }
                        Button { navigate(.people(.relations(author.id, followers: true))) } label: { stat("粉丝", info.fans) }
                    }.buttonStyle(.plain)
                    if author.id != client.uid { Button(info.following ? "取消关注" : "关注博主") { changeFollow() }.buttonStyle(.bordered).disabled(busy) }
                }
                if let error { Text(error).font(.caption); Button("重新加载资料") { reloadID = UUID() }.buttonStyle(.borderless) }
                else if info == nil { ProgressView("正在加载资料").font(.caption) }
            }.padding(16)
        }.background(CoboDesign.surface).clipShape(RoundedRectangle(cornerRadius: 18)).task(id: reloadID) {
            if info?.author.id != author.id || error != nil { await load() }
        }
    }
    private func stat(_ title: String, _ value: String?) -> some View {
        VStack(spacing: 3) { Text(value?.nonempty ?? "—").font(.headline.monospacedDigit()); Text(title).font(.caption).foregroundStyle(.secondary) }
            .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()).accessibilityElement(children: .ignore)
            .accessibilityLabel(title).accessibilityValue(value?.nonempty ?? "未提供")
    }
    private func load() async {
        do { let result = try await client.api.profile(author); try Task.checkCancellation(); info = result; error = nil }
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
