import SwiftUI
import WebKit
import OSLog

struct AccountScreen: View {
    @Environment(Client.self) private var client
    @AppStorage("appearance") private var appearance = "system"
    @State private var confirmLogout = false
    @State private var compose = false

    var body: some View {
        Form {
            Section("账号") {
                if let uid = client.uid {
                    let account = Author(["id": uid, "screen_name": "我的微博"])
                    ProfileHeader(author: account).id(uid)
                    NavigationLink(value: Route.author(account)) { Label("我的微博", systemImage: "person.crop.circle") }
                    Button("退出登录", role: .destructive) { confirmLogout = true }
                } else {
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.fill").font(.largeTitle).foregroundStyle(.tint).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("游客").font(.title3.bold())
                            Text("收藏、浏览历史与稍后再看保存在本机").font(.footnote).foregroundStyle(.secondary)
                        }
                    }.padding(.vertical, 4)
                    Button("登录微博", systemImage: "person.crop.circle.badge.plus") { client.loginSheet = true }
                }
            }
            Section("本机资料") {
                NavigationLink(value: Route.readLater) { Label("稍后再看（\(client.library.readLater.count)）", systemImage: "text.badge.plus") }
                NavigationLink(value: Route.saved) { Label("本地收藏（\(client.library.saved.count)）", systemImage: "bookmark") }
                NavigationLink(value: Route.history) { Label("浏览历史（\(client.library.history.count)）", systemImage: "clock") }
                if client.signedIn { Button(client.library.draft.isEmpty ? "写微博" : "继续编辑草稿", systemImage: "square.and.pencil") { compose = true } }
            }
            Section("显示") {
                Picker("外观", selection: $appearance) { Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark") }
                NavigationLink { DockSettings() } label: { Label("自定义底栏", systemImage: "slider.horizontal.3") }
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
        List(items) { post in PostRow(original: post) }.listStyle(.plain).scrollContentBackground(.hidden).background(CoboDesign.canvas)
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
                    NavigationLink(value: Route.chat(item)) {
                        HStack(spacing: 12) {
                            Image(systemName: item.isGroup ? "person.2.fill" : "bubble.left.fill").foregroundStyle(.tint).frame(width: 40, height: 40).background(CoboDesign.canvas, in: Circle()).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) { Text(item.name).font(.headline); Text(item.excerpt).font(.subheadline).lineLimit(2).foregroundStyle(.secondary) }
                        }
                    }.coboReadingCard()
                }
            } else { LoginPrompt(title: "登录后查看消息", symbol: "bubble.left.and.bubble.right").frame(maxWidth: .infinity, maxHeight: .infinity).background(CoboDesign.canvas) }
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
    @State private var visit = LoginNavigation.Visit(page: .signIn)
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("在微博官方页面完成登录和验证后会自动返回；未返回可点「检查登录」。").font(.footnote).padding(8)
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.red).padding(6)
                    Button("继续到微博移动站") { open(.mobileHome) }
                    Button("重新打开登录页") { open(.signIn) }
                }
                LoginWebView(store: client.webStore, visit: visit, ready: check, failed: { message = $0 })
            }.navigationTitle("微博官方登录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { attempt?.cancel(); dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if attempt != nil { ProgressView("检查中") } else { Button("检查登录", action: check) }
                }
            }
        }.onDisappear { attempt?.cancel() }
    }

    private func open(_ page: LoginNavigation.Visit.Page) {
        message = nil; visit = LoginNavigation.Visit(page: page)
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
    static let sinaPassportHost = "passport.sina.cn"
    struct Visit {
        enum Page { case signIn, mobileHome }
        let page: Page
        let id = UUID()
        var url: URL { page == .signIn ? LoginNavigation.entry : LoginNavigation.mobileHome }
    }
    private static func httpsHost(_ url: URL?) -> String? {
        guard let url, url.scheme == "https", url.user == nil, url.password == nil, url.port == nil || url.port == 443 else { return nil }
        return url.host?.lowercased()
    }
    static func trusted(_ url: URL?) -> Bool {
        guard let host = httpsHost(url) else { return false }
        return ["weibo.cn", "weibo.com", "sina.com.cn"].contains { host == $0 || host.hasSuffix("." + $0) }
    }
    static func allowsWebNavigation(_ url: URL?) -> Bool { trusted(url) || httpsHost(url) == sinaPassportHost }
    static func landing(_ url: URL?) -> Bool {
        guard trusted(url), let url, ["m.weibo.cn", "weibo.com", "www.weibo.com"].contains(url.host?.lowercased() ?? "") else { return false }
        return url.path.isEmpty || url.path == "/" || url.path.hasPrefix("/u/")
    }
    enum VerificationAction: Equatable { case open(URL), finish }
    static func verificationAction(_ link: URL?, from source: URL?) -> VerificationAction? {
        guard trusted(source), let link, ["sinaweibo", "weibo"].contains(link.scheme?.lowercased() ?? ""),
              let host = link.host?.lowercased(), link.user == nil, link.password == nil, link.port == nil else { return nil }
        let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems ?? []
        if host == "browser", link.path == "/close" { return .finish }
        guard link.path.isEmpty || link.path == "/" else { return nil }
        if host == "verify", items.contains(URLQueryItem(name: "type", value: "close")) { return .finish }
        guard ["browser", "slidebrowser"].contains(host) else { return nil }
        let destinations = items.filter { $0.name == "url" }
        guard destinations.count == 1, let value = destinations.first?.value, let target = URL(string: value), trusted(target) else { return nil }
        return .open(target)
    }
}

struct LoginWebView: UIViewRepresentable {
    let store: WKWebsiteDataStore
    let visit: LoginNavigation.Visit
    let ready: () -> Void
    let failed: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(ready: ready, failed: failed) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration(); config.websiteDataStore = store
        let web = WKWebView(frame: .zero, configuration: config), coordinator = context.coordinator
        coordinator.web = web; web.navigationDelegate = coordinator; web.uiDelegate = coordinator
        store.httpCookieStore.add(coordinator); web.allowsBackForwardNavigationGestures = true
        coordinator.load(visit, in: web); return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) { context.coordinator.load(visit, in: uiView) }
    static func dismantleUIView(_ web: WKWebView, coordinator: Coordinator) {
        web.configuration.websiteDataStore.httpCookieStore.remove(coordinator)
        coordinator.web = nil; web.stopLoading(); web.navigationDelegate = nil; web.uiDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
        weak var web: WKWebView?
        private var forwarded = false
        private var resumedAfterClose = false
        private var lastFingerprint: String?
        private var lastVisit: UUID?
        let ready: () -> Void
        let failed: (String) -> Void
        init(ready: @escaping () -> Void, failed: @escaping (String) -> Void) { self.ready = ready; self.failed = failed }
        func load(_ visit: LoginNavigation.Visit, in webView: WKWebView) {
            guard visit.id != lastVisit else { return }
            lastVisit = visit.id; forwarded = false; resumedAfterClose = false; lastFingerprint = nil
            webView.load(URLRequest(url: visit.url))
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let url = navigationAction.request.url
            if let action = LoginNavigation.verificationAction(url, from: navigationAction.sourceFrame.request.url) {
                decisionHandler(.cancel); handle(action, link: url, in: webView); return
            }
            if navigationAction.targetFrame?.isMainFrame == false {
                let isWebFrame = ["https", "http", "about", "data", "blob", "javascript"].contains(url?.scheme?.lowercased() ?? "")
                decisionHandler(isWebFrame ? .allow : .cancel); return
            }
            guard LoginNavigation.allowsWebNavigation(url) else {
                decisionHandler(.cancel); reportBlocked(url); return
            }
            if url?.host?.lowercased() == LoginNavigation.sinaPassportHost { trace("passport.allowed", url) }
            decisionHandler(.allow)
        }
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            guard navigationAction.targetFrame == nil else { return nil }
            if LoginNavigation.allowsWebNavigation(navigationAction.request.url) { webView.load(navigationAction.request) }
            else if let action = LoginNavigation.verificationAction(navigationAction.request.url, from: navigationAction.sourceFrame.request.url) { handle(action, link: navigationAction.request.url, in: webView) }
            else { reportBlocked(navigationAction.request.url) }
            return nil
        }
        private func handle(_ action: LoginNavigation.VerificationAction, link: URL?, in webView: WKWebView) {
            switch action {
            case .open(let target): trace("callback.open", link); webView.load(URLRequest(url: target))
            case .finish: trace("callback.finish", link); checkCookies(resumeAfterClose: true)
            }
        }
        private func reportBlocked(_ url: URL?) {
            trace("navigation.blocked", url)
            failed("为保护账号，未打开不受支持的登录地址。若已完成官方验证，可点「继续到微博移动站」；否则请在当前页面完成验证。")
        }
        private func trace(_ decision: String, _ url: URL?) {
            #if DEBUG
            let scheme = url?.scheme?.lowercased() ?? ""
            let kind = ["http", "https", "weibo", "sinaweibo", "about"].contains(scheme) ? scheme : "other"
            let host = url?.host?.lowercased() ?? ""
            let site = host == LoginNavigation.sinaPassportHost ? host : (["weibo.cn", "weibo.com", "sina.com.cn"].first { host == $0 || host.hasSuffix("." + $0) } ?? "other")
            Logger(subsystem: "com.cobo.app.native", category: "LoginNavigation").notice("decision=\(decision, privacy: .public) scheme=\(kind, privacy: .public) site=\(site, privacy: .public) host=\(host, privacy: .private(mask: .hash))")
            #endif
        }
        func webViewDidClose(_ webView: WKWebView) { checkCookies(resumeAfterClose: true) }
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { checkCookies() }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if LoginNavigation.landing(webView.url), webView.url?.host?.lowercased() != "m.weibo.cn", !forwarded {
                forwarded = true; webView.load(URLRequest(url: LoginNavigation.mobileHome)); return
            }
            checkCookies()
        }
        func cookiesDidChange(in cookieStore: WKHTTPCookieStore) { checkCookies() }
        private func checkCookies(resumeAfterClose: Bool = false) {
            guard let web, let source = web.url, LoginNavigation.trusted(source) else { return }
            Task {
                let cookies = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
                guard self.web === web, LoginNavigation.trusted(web.url) else { return }
                guard let fingerprint = Client.sessionFingerprint(cookies) else {
                    if resumeAfterClose, !resumedAfterClose, web.url == source, source != LoginNavigation.mobileHome {
                        resumedAfterClose = true; web.load(URLRequest(url: LoginNavigation.mobileHome))
                    }
                    return
                }
                guard fingerprint != lastFingerprint else { return }
                lastFingerprint = fingerprint; ready()
            }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            reportNavigationFailure(error as NSError)
        }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            reportNavigationFailure(error as NSError)
        }
        private func reportNavigationFailure(_ error: NSError) {
            let frameLoadInterruptedByPolicyChange = 102
            if error.domain == "WebKitErrorDomain", error.code == frameLoadInterruptedByPolicyChange {
                trace("webkit.interrupted", error.userInfo[NSURLErrorFailingURLErrorKey] as? URL); return
            }
            if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
            failed(error.localizedDescription)
        }
    }
}
