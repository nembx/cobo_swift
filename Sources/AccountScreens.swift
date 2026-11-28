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
                } else if client.demo { Label("离线示例 · 不会发送网络请求", systemImage: "airplane") }
                else { Button("登录微博", systemImage: "person.crop.circle.badge.plus") { client.loginSheet = true } }
            }
            Section("本机资料") {
                NavigationLink(value: Route.saved) { Label("本地收藏（\(client.library.saved.count)）", systemImage: "bookmark") }
                NavigationLink(value: Route.history) { Label("浏览历史（\(client.library.history.count)）", systemImage: "clock") }
                if client.signedIn { Button(client.library.draft.isEmpty ? "写微博" : "继续编辑草稿", systemImage: "square.and.pencil") { compose = true } }
            }
            Section("显示") {
                Picker("外观", selection: $appearance) { Text("跟随系统").tag("system"); Text("浅色").tag("light"); Text("深色").tag("dark") }
            }
            Section {
                Button(client.demo ? "退出示例，返回微博" : "体验离线示例", systemImage: "rectangle.stack") { Task { await client.toggleDemo() } }
            } footer: { Text("示例包含固定的图文时间线，可在没有账号或网络时体验滚动、看图和详情。示例与真实账号的收藏和历史分开。") }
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
        .sheet(isPresented: $compose) { Composer(action: .message(conversation)) { refreshID = UUID() } }
    }
}

struct LoginScreen: View {
    @Environment(Client.self) private var client
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    @State private var reload = UUID()
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text("请在微博官方页面完成登录，然后点「完成」。").font(.footnote).padding(8)
                if let message { Text(message).font(.footnote).foregroundStyle(.red).padding(6); Button("重新打开登录页") { self.message = nil; reload = UUID() } }
                LoginWebView { message = $0 }.id(reload)
            }.navigationTitle("微博官方登录").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("完成") { busy = true; Task { defer { busy = false }; do { try await client.confirmLogin() } catch { message = error.localizedDescription } } } }
                }
            }
        }.interactiveDismissDisabled(busy)
    }
}

private struct LoginWebView: UIViewRepresentable {
    let failed: (String) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(failed: failed) }
    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(); web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: URL(string: "https://passport.weibo.cn/signin/login?entry=wapsso&r=https%3A%2F%2Fm.weibo.cn%2F")!)); return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let failed: (String) -> Void
        init(failed: @escaping (String) -> Void) { self.failed = failed }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard navigationAction.targetFrame?.isMainFrame != false else { decisionHandler(.allow); return }
            let url = navigationAction.request.url, host = url?.host?.lowercased() ?? ""
            let trusted = url?.scheme == "https" && ["weibo.cn", "weibo.com", "sina.com.cn"].contains { host == $0 || host.hasSuffix("." + $0) }
            decisionHandler(trusted ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed(error.localizedDescription) }
        }
    }
}
