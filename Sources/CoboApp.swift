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
    @AppStorage("app.textSize") private var textSize = AppTextSize.system

    var body: some Scene {
        WindowGroup {
            @Bindable var client = client
            Group {
                if client.ready {
                    CoboTabShell().id(client.identity)
                } else { ProgressView("正在准备微博…") }
            }
            .environment(client).task { await client.start() }
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .sheet(isPresented: $client.loginSheet) { LoginScreen().environment(client) }
            .alert("存储错误", isPresented: Binding(get: { client.storageError != nil }, set: { if !$0 { client.storageError = nil } })) { Button("知道了") {} } message: { Text(client.storageError ?? "") }
            .transformEnvironment(\.dynamicTypeSize) { $0 = textSize.resolve(system: $0) }
        }
    }
}

enum Route: Hashable { case post(Post), editHistory(String), author(Author), discover, search(String), people(PeopleSource), saved, history, readLater, readingPost(Post), thread(Post, Reply), chat(Conversation) }
private struct NavigateKey: EnvironmentKey { static let defaultValue: (Route) -> Void = { _ in } }
extension EnvironmentValues {
    var navigate: (Route) -> Void {
        get { self[NavigateKey.self] }
        set { self[NavigateKey.self] = newValue }
    }
}

struct NavRoot<Root: View>: View {
    @Environment(Client.self) private var client
    @Binding var path: [Route]
    @ViewBuilder let root: () -> Root
    var body: some View {
        NavigationStack(path: $path) {
            root().navigationDestination(for: Route.self) { route in
                switch route {
                case .post(let post): DetailScreen(initial: post)
                case .editHistory(let mid): EditHistoryScreen(mid: mid)
                case .author(let author): FeedScreen(feed: .user(author)).navigationTitle(author.name)
                case .search(let term): SearchScreen(term: term)
                case .discover: DiscoverScreen()
                case .people(let source): PeopleScreen(source: source).navigationTitle(source.title)
                case .saved: LibraryScreen(saved: true)
                case .history: LibraryScreen(saved: false)
                case .readLater: ReadLaterScreen()
                case .readingPost(let post): DetailScreen(initial: post).onAppear { client.setRead(post.id, to: true) }
                case .thread(let post, let root): CommentThread(post: post, root: root)
                case .chat(let conversation): ChatScreen(conversation: conversation)
                }
            }
        }.environment(\.navigate) { path.append($0) }
    }
}

struct PagedList<Item: Identifiable, Header: View, Row: View>: View {
    let empty: String
    var refresh: Binding<UUID?> = .constant(nil)
    var restore: (() async -> Page<Item>?)? = nil
    let fetch: (String?) async throws -> Page<Item>
    @ViewBuilder let header: () -> Header
    @ViewBuilder let row: (Item) -> Row
    @State private var pager = Pager<Item>()

    var body: some View {
        List {
            header()
            PagedRows(pager: pager, empty: empty, fetch: fetch, row: row)
        }.listStyle(.plain).scrollContentBackground(.hidden).background(CoboDesign.canvas)
        .overlay(alignment: .top) {
            if refresh.wrappedValue != nil && pager.loading { ProgressView("正在刷新").font(.caption).padding(8).background(.regularMaterial, in: Capsule()).allowsHitTesting(false) }
        }
        .refreshable { await pager.load(first: true, fetch: fetch) }
        .task(id: refresh.wrappedValue) {
            if let request = refresh.wrappedValue {
                await pager.load(first: true, fetch: fetch)
                if !Task.isCancelled && refresh.wrappedValue == request { refresh.wrappedValue = nil }
            } else if !pager.started {
                await pager.load(first: true) { cursor in
                    if let saved = await restore?() { return saved }
                    return try await fetch(cursor)
                }
            }
        }
    }
}

struct PagedRows<Item: Identifiable, Row: View>: View {
    let pager: Pager<Item>, empty: String, fetch: Pager<Item>.Fetch
    @ViewBuilder let row: (Item) -> Row
    @Environment(Client.self) private var client

    var body: some View {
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
    }
}

struct LoginPrompt: View {
    var title = "需要微博账号", symbol = "person.crop.circle"
    @Environment(Client.self) private var client
    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text("在微博官方页面登录后即可继续。")
        } actions: {
            Button("登录微博") { client.loginSheet = true }.buttonStyle(.borderedProminent)
        }
    }
}
