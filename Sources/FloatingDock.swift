import SwiftUI

private enum DockItem: String, Identifiable {
    case messages, feed, profile, discover, saved

    var id: Self { self }
    var title: String {
        switch self {
        case .messages: "消息"
        case .feed: "微博"
        case .profile: "我"
        case .discover: "发现"
        case .saved: "本地收藏"
        }
    }
    var icon: String {
        switch self {
        case .messages: "bubble.left.and.bubble.right"
        case .feed: "rectangle.stack"
        case .profile: "person.crop.circle"
        case .discover: "magnifyingglass"
        case .saved: "bookmark"
        }
    }

    static let primaryTabs: [Self] = [.messages, .feed, .profile]
    static let shortcuts: [Self] = [.discover, .saved]
    static let defaultOrder = primaryTabs.map(\.rawValue).joined(separator: ",")

    static func ordered(_ raw: String) -> [Self] {
        let savedOrder = raw.split(separator: ",").compactMap { Self(rawValue: String($0)) }
        return (savedOrder.filter(primaryTabs.contains) + primaryTabs).reduce(into: []) { items, item in
            if !items.contains(item) { items.append(item) }
        }
    }

    static func shortcut(_ raw: String) -> Self? { shortcuts.first { $0.rawValue == raw } }
}

struct DockSettings: View {
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""

    var body: some View {
        List {
            Picker("快捷标签", selection: Binding(get: { DockItem.shortcut(shortcut)?.rawValue ?? "" }, set: { shortcut = $0 })) {
                Text("不显示").tag("")
                ForEach(DockItem.shortcuts) { Text($0.title).tag($0.rawValue) }
            }
            Section("标签顺序") {
                ForEach(DockItem.ordered(order)) { item in Label(item.title, systemImage: item.icon) }
                    .onMove { offsets, target in
                        var items = DockItem.ordered(order)
                        items.move(fromOffsets: offsets, toOffset: target)
                        order = items.map(\.rawValue).joined(separator: ",")
                    }
            }
            Button("恢复默认底栏") { order = DockItem.defaultOrder; shortcut = "" }
        }.environment(\.editMode, .constant(.active)).navigationTitle("自定义底栏")
    }
}

struct CoboTabShell: View {
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""
    @State private var selection = DockItem.feed
    @State private var feedPath: [Route] = []
    @State private var messagesPath: [Route] = []
    @State private var profilePath: [Route] = []
    @State private var discoverPath: [Route] = []
    @State private var savedPath: [Route] = []
    @State private var feedScrolled = false
    @State private var topRequest = 0

    private var items: [DockItem] {
        let primary = DockItem.ordered(order)
        guard let shortcut = DockItem.shortcut(shortcut) else { return primary }
        return primary + [shortcut]
    }

    var body: some View {
        if #available(iOS 26, *) {
            TabView(selection: $selection) {
                ForEach(items) { item in
                    Tab(item.title, systemImage: item.icon, value: item) { tabContent(item) }
                }
            }
            .tabViewBottomAccessory {
                if selection == .feed && feedPath.isEmpty && feedScrolled {
                    ScrollToTopAccessory { topRequest += 1 }
                }
            }
            .tabBarMinimizeBehavior(selection == .feed && feedPath.isEmpty ? .onScrollDown : .never)
        } else {
            TabView(selection: $selection) {
                ForEach(items) { item in
                    tabContent(item).tabItem { Label(item.title, systemImage: item.icon) }.tag(item)
                }
            }
        }
    }

    @ViewBuilder private func tabContent(_ item: DockItem) -> some View {
        switch item {
        case .messages: NavRoot(path: $messagesPath) { InboxScreen() }
        case .feed: NavRoot(path: $feedPath) { HomeScreen(feedScrolled: $feedScrolled, topRequest: $topRequest) }
        case .profile: NavRoot(path: $profilePath) { AccountScreen() }
        case .discover: NavRoot(path: $discoverPath) { DiscoverScreen() }
        case .saved: NavRoot(path: $savedPath) { LibraryScreen(saved: true) }
        }
    }
}

@available(iOS 26, *)
struct ScrollToTopAccessory: View {
    let action: () -> Void
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    var body: some View {
        if placement == .inline {
            ScrollToTopButton(action: action)
        }
    }
}

struct ScrollToTopButton: View {
    let action: () -> Void

    var body: some View {
        HStack {
            Spacer(minLength: 0)
            Button(action: action) {
                Image(systemName: "arrow.up.to.line")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .contentShape(Circle())
                    .coboGlass(in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到顶部")
            .accessibilityHint("滚动到时间线顶部")
            .accessibilityIdentifier("scroll-to-top")
        }
        .padding(.horizontal, 16)
    }
}
