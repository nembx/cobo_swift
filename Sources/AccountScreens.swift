import SwiftUI
import WebKit

struct AccountScreen: View {
    @Environment(Client.self) private var client
    @AppStorage("appearance") private var appearance = "system"
    @State private var confirmLogout = false
    @State private var compose = false

    var body: some View {
        Form {
            Section("账号") {
                if let uid = client.uid {
                    NavigationLink(value: Route.author(Author(["id": uid, "screen_name": "我的微博"]))) { Label("我的微博 · \(uid)", systemImage: "person.crop.circle") }
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                } else { Button("登录微博", systemImage: "person.crop.circle.badge.plus") { client.loginSheet = true } }
            }
            Section("本机资料") {
                NavigationLink(value: Route.readLater) { Label("稍后再看（\(client.library.readLater.count)）", systemImage: "text.badge.plus") }
                NavigationLink(value: Route.saved) { Label("本地收藏（\(client.library.saved.count)）", systemImage: "bookmark") }
                NavigationLink(value: Route.history) { Label("浏览历史（\(client.library.history.count)）", systemImage: "clock") }
                if client.signedIn { Button(client.library.draft.isEmpty ? "写微博" : "继续编辑草稿", systemImage: "square.and.pencil") { compose = true } }
            }
            Section("显示") {
                Picker("外观", selection: $appearance) { Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark") }
            }
            if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                Section("关于") { LabeledContent("版本", value: "\(version)（Build \(build)）") }
            }
        }.navigationTitle("我")
        .confirmationDialog("退出微博账号？本机资料会保留在该账号下。", isPresented: $confirmLogout, titleVisibility: .visible) { Button("退出登录", role: .destructive) { Task { await client.signOut() } } }
        .sheet(isPresented: $compose) { Composer(action: .publish) }
    }
}

struct LibraryScreen: View {
    let saved: Bool
    @Environment(Client.self) private var client
    @State private var clear = false
    var body: some View {
        let items = saved ? client.library.saved : client.library.history
        List(items) { post in PostRow(original: post) }.listStyle(.plain)
            .overlay { if items.isEmpty { ContentUnavailableView(saved ? "暂无收藏" : "暂无浏览记录", systemImage: saved ? "bookmark" : "clock") } }
            .navigationTitle(saved ? "本地收藏" : "浏览历史")
            .toolbar { if !saved && !items.isEmpty { Button("清空", role: .destructive) { clear = true } } }
            .confirmationDialog("清空浏览历史？", isPresented: $clear) { Button("清空历史", role: .destructive) { client.clearHistory() } }
    }
}

struct InboxScreen: View {
    @Environment(Client.self) private var client
    var body: some View {
        Group {
            if client.signedIn {
                PagedList(empty: "暂时没有私信", fetch: { try await client.api.inbox($0) }) { EmptyView() } row: { item in
                    NavigationLink(value: Route.chat(item)) { VStack(alignment: .leading) { Text(item.name).font(.headline); Text(item.excerpt).lineLimit(2).foregroundStyle(.secondary) } }
                }
            } else { LoginPrompt() }
        }.navigationTitle("消息")
    }
}

struct ChatScreen: View {
    let conversation: Conversation
    @Environment(Client.self) private var client
    @State private var compose = false
    @State private var refreshID = UUID()
    var body: some View {
        PagedList(empty: "暂无消息", fetch: { try await client.api.chat(conversation, cursor: $0) }) { Text("最新消息").font(.caption).foregroundStyle(.secondary) } row: { entry in
            VStack(alignment: .leading, spacing: 4) {
                Text("\(entry.sender == client.uid ? "我" : conversation.isGroup ? entry.sender : conversation.name) · \(entry.date)").font(.caption).foregroundStyle(.secondary)
                Text(entry.text).textSelection(.enabled)
            }
        }.id(refreshID).navigationTitle(conversation.name).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("发私信", systemImage: "square.and.pencil") { compose = true } }
        .sheet(isPresented: $compose) { Composer(action: .message(conversation), onSent: { refreshID = UUID() }) }
    }
}

struct LoginScreen: View {
    @Environment(Client.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var attempt: Task<Void, Never>?
    @State private var message: String?
    @State private var reload = UUID()
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("在微博官方页面完成登录和验证后会自动返回；未返回可点「检查登录」。").font(.footnote).padding(8)
                if let message { Text(message).font(.footnote).foregroundStyle(.red).padding(6); Button("重新打开登录页") { self.message = nil; reload = UUID() } }
                LoginWebView(store: client.webStore, ready: check, failed: { message = $0 }).id(reload)
            }.navigationTitle("微博官方登录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { attempt?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if attempt != nil { ProgressView("检查中") } else { Button("检查登录", action: check) }
                }
            }
        }.onDisappear { attempt?.cancel() }
    }

    private func check() {
        guard attempt == nil else { return }
        message = nil
        attempt = Task {
            defer { attempt = nil }
            do { try await client.confirmLogin() }
            catch { if !Task.isCancelled { message = error.localizedDescription } }
        }
    }
}

enum LoginNavigation {
    static let mobileHome = URL(string: "https://m.weibo.cn/")!
    static let entry = URL(string: "https://passport.weibo.cn/signin/login?entry=wapsso&r=https%3A%2F%2Fm.weibo.cn%2F")!
    static func trusted(_ url: URL?) -> Bool {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        return ["weibo.cn", "weibo.com", "sina.com.cn"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
    static func landing(_ url: URL?) -> Bool {
        guard trusted(url), let url, ["m.weibo.cn", "weibo.com", "www.weibo.com"].contains(url.host?.lowercased() ?? "") else { return false }
        return url.path.isEmpty || url.path == "/" || url.path.hasPrefix("/u/")
    }
}

struct LoginWebView: UIViewRepresentable {
    let store: WKWebsiteDataStore
    let ready: () -> Void
    let failed: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(ready: ready, failed: failed) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = store
        let web = WKWebView(frame: .zero, configuration: config), coordinator = context.coordinator
        coordinator.web = web; web.navigationDelegate = coordinator; web.uiDelegate = coordinator
        store.httpCookieStore.add(coordinator); web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: LoginNavigation.entry)); return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        coordinator.web = nil; web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        weak var web: WKWebView?
        private var forwarded = false
        private var lastFingerprint: String?
        let ready: () -> Void
        let failed: (String) -> Void
        init(ready: @escaping () -> Void, failed: @escaping (String) -> Void) { self.ready = ready; self.failed = failed }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
            decisionHandler(LoginNavigation.trusted(navigationAction.request.url) ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil, LoginNavigation.trusted(navigationAction.request.url) { webView.load(navigationAction.request) }
            return nil
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard LoginNavigation.landing(webView.url) else { return }
            if webView.url?.host?.lowercased() != "m.weibo.cn", !forwarded {
                forwarded = true; webView.load(URLRequest(url: LoginNavigation.mobileHome)); return
            }
            checkCookies()
        }
        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { checkCookies() }
        private func checkCookies() {
            guard let web, web.url?.host == "m.weibo.cn", LoginNavigation.landing(web.url) else { return }
            Task {
                let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard self.web === web, web.url?.host == "m.weibo.cn", LoginNavigation.landing(web.url), let fingerprint = Client.sessionFingerprint(cookies), fingerprint != lastFingerprint else { return }
                lastFingerprint = fingerprint; ready()
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed(error.localizedDescription) }
        }
    }
}
