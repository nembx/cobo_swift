import SwiftUI

@main
struct CoboApp: App {
    @State private var client: Client = {
        #if DEBUG && targetEnvironment(simulator)
        if let testing = UITestTransport.clientForTests() { return testing }
        #endif
        return Client()
    }()
    @AppStorage("appearance") private var appearance = "system"

    var body: some Scene {
        WindowGroup {
            @Bindable var client = client
            Group {
                if client.ready {
                    TabView {
                        NavRoot { HomeScreen() }.tabItem { Label("微博", systemImage: "rectangle.stack") }
                        NavRoot { DiscoverScreen() }.tabItem { Label("发现", systemImage: "magnifyingglass") }
                        NavRoot { InboxScreen() }.tabItem { Label("消息", systemImage: "bubble.left.and.bubble.right") }
                        NavRoot { AccountScreen() }.tabItem { Label("我", systemImage: "person.crop.circle") }
                    }.id(client.identity)
                } else { ProgressView("正在准备微博…") }
            }
            .environment(client).task { await client.start() }
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .sheet(isPresented: $client.loginSheet) { LoginScreen().environment(client) }
            .alert("存储错误", isPresented: Binding(get: { client.storageError != nil }, set: { if !$0 { client.storageError = nil } })) { Button("知道了") {} } message: { Text(client.storageError ?? "") }
        }
    }
}

enum Route: Hashable { case post(Post), author(Author), search(String), people(PeopleSource), saved, history, readLater, readingPost(Post), thread(Post, Reply), reposts(Post), chat(Conversation) }
private struct NavigateKey: EnvironmentKey { static let defaultValue: (Route) -> Void = { _ in } }
extension EnvironmentValues {
    var navigate: (Route) -> Void {
        get { self[NavigateKey.self] }
        set { self[NavigateKey.self] = newValue }
    }
}

struct NavRoot<Root: View>: View {
    @Environment(Client.self) private var client
    @ViewBuilder let root: () -> Root
    @State private var path: [Route] = []
    var body: some View {
        NavigationStack(path: $path) {
            root().navigationDestination(for: Route.self) { route in
                switch route {
                case .post(let post): DetailScreen(initial: post)
                case .author(let author): FeedScreen(feed: .user(author)).navigationTitle(author.name)
                case .search(let term): SearchScreen(term: term)
                case .people(let source): PeopleScreen(source: source).navigationTitle(source.title)
                case .saved: LibraryScreen(saved: true)
                case .history: LibraryScreen(saved: false)
                case .readLater: ReadLaterScreen()
                case .readingPost(let post): DetailScreen(initial: post).onAppear { client.setRead(post.id, to: true) }
                case .thread(let post, let root): CommentThread(post: post, root: root)
                case .reposts(let post): RepostList(post: post)
                case .chat(let conversation): ChatScreen(conversation: conversation)
                }
            }
        }.environment(\.navigate) { path.append($0) }
    }
}

struct PagedList<Item: Identifiable, Header: View, Row: View>: View {
    let empty: String
    var restore: (() async -> Page<Item>?)? = nil
    let fetch: (String?) async throws -> Page<Item>
    @ViewBuilder let header: () -> Header
    @ViewBuilder let row: (Item) -> Row
    @State private var pager = Pager<Item>()
    @Environment(Client.self) private var client

    var body: some View {
        List {
            header()
            ForEach(pager.items) { item in row(item) }
            if let error = pager.error {
                VStack(spacing: 10) {
                    Label("载入失败", systemImage: "exclamationmark.circle").font(.headline)
                    Text(error).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if pager.authRequired { Button("登录或重新验证微博") { client.loginSheet = true }.buttonStyle(.borderedProminent) }
                    Button("重试") { Task { await pager.load(first: pager.failedFirst, fetch: fetch) } }.buttonStyle(.bordered)
                }.frame(maxWidth: .infinity).padding(.vertical)
            } else if let cursor = pager.cursor {
                ProgressView().frame(maxWidth: .infinity).task(id: cursor) { await pager.load(first: false, fetch: fetch) }
            } else if pager.items.isEmpty {
                if pager.started { ContentUnavailableView(empty, systemImage: "tray") }
                else { ProgressView().frame(maxWidth: .infinity) }
            }
        }.listStyle(.plain).refreshable { await pager.load(first: true, fetch: fetch) }
        .task {
            if !pager.started {
                await pager.load(first: true) { cursor in
                    if let saved = await restore?() { return saved }
                    return try await fetch(cursor)
                }
            }
        }
    }
}

struct LoginPrompt: View {
    @Environment(Client.self) private var client
    var body: some View {
        ContentUnavailableView {
            Label("需要微博账号", systemImage: "person.crop.circle")
        } description: {
            Text("在微博官方页面登录后即可继续。")
        } actions: {
            Button("登录微博") { client.loginSheet = true }.buttonStyle(.borderedProminent)
        }
    }
}
