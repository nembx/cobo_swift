import SwiftUI

private enum DockItem: String, CaseIterable, Identifiable {
    case messages, feed, profile, publish
    var id: Self { self }
    var title: String { switch self { case .messages: "消息"; case .feed: "微博"; case .profile: "我"; case .publish: "发微博" } }
    var icon: String { switch self { case .messages: "bubble.left.and.bubble.right"; case .feed: "rectangle.stack"; case .profile: "person.crop.circle"; case .publish: "plus" } }
    static let defaultOrder = allCases.map(\.rawValue).joined(separator: ",")
    static func ordered(_ raw: String) -> [Self] {
        (raw.split(separator: ",").compactMap { Self(rawValue: String($0)) } + allCases).reduce(into: []) { items, item in
            if !items.contains(item) { items.append(item) }
        }
    }
}

private enum DockShortcut: String, CaseIterable, Identifiable {
    case discover, saved
    var id: Self { self }
    var title: String { self == .discover ? "搜索与发现" : "本地收藏" }
    var icon: String { self == .discover ? "magnifyingglass" : "bookmark" }
}

struct DockSettings: View {
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""
    var body: some View {
        List {
            Picker("左侧快捷按钮", selection: Binding(get: { DockShortcut(rawValue: shortcut)?.rawValue ?? "" }, set: { shortcut = $0 })) {
                Text("不显示").tag(""); ForEach(DockShortcut.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Section {
                ForEach(DockItem.ordered(order)) { item in Label(item.title, systemImage: item.icon) }
                    .onMove { offsets, target in
                        var items = DockItem.ordered(order); items.move(fromOffsets: offsets, toOffset: target)
                        order = items.map(\.rawValue).joined(separator: ",")
                    }
            } header: { Text("按钮顺序") } footer: { Text("前三项在胶囊内，最后一项是独立圆钮。") }
            Button("恢复默认底栏") { order = DockItem.defaultOrder; shortcut = "" }
        }.environment(\.editMode, .constant(.active)).navigationTitle("自定义底栏")
    }
}

struct CoboTabShell: View {
    @Environment(Client.self) private var client
    @State private var selection = DockItem.feed
    @State private var feedPath: [Route] = []
    @State private var messagesPath: [Route] = []
    @State private var profilePath: [Route] = []
    @State private var compose = false
    @State private var lastFeedTap: ContinuousClock.Instant?
    @State private var feedRefresh: UUID?
    @State private var feedScrolled = false
    @State private var topRequest = 0

    var body: some View {
        TabView(selection: $selection) {
            NavRoot(path: $feedPath) { HomeScreen(refresh: $feedRefresh, scrolled: $feedScrolled, topRequest: topRequest) }.toolbar(.hidden, for: .tabBar).tag(DockItem.feed)
            NavRoot(path: $messagesPath) { InboxScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.messages)
            NavRoot(path: $profilePath) { AccountScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.profile)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !showingDetail {
                FloatingDock(selection: selection, compact: selection == .feed && feedPath.isEmpty && feedScrolled,
                             choose: choose, refresh: refreshFeed, shortcutAction: run, scrollToTop: { topRequest += 1 })
            }
        }
        .sheet(isPresented: $compose) { Composer(action: .publish) }
    }

    private var showingDetail: Bool {
        let path = selection == .feed ? feedPath : selection == .profile ? profilePath : messagesPath
        switch path.last { case .post, .readingPost: return true; default: return false }
    }

    private func choose(_ item: DockItem) {
        if item == .feed {
            let now = ContinuousClock.now
            if let lastFeedTap, lastFeedTap.duration(to: now) <= .milliseconds(350) { refreshFeed(); return }
            lastFeedTap = now
        } else { lastFeedTap = nil }
        if item == .publish {
            if client.signedIn { compose = true } else { client.loginSheet = true }
        } else { selection = item }
    }

    private func refreshFeed() {
        lastFeedTap = nil; feedPath.removeAll(); selection = .feed; feedRefresh = UUID()
    }

    private func run(_ action: DockShortcut) {
        lastFeedTap = nil
        switch action {
        case .discover: feedPath = [.discover]; selection = .feed
        case .saved: profilePath = [.saved]; selection = .profile
        }
    }
}

private struct FloatingDock: View {
    let selection: DockItem, compact: Bool
    let choose: (DockItem) -> Void, refresh: () -> Void, shortcutAction: (DockShortcut) -> Void, scrollToTop: () -> Void
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var highlight

    var body: some View {
        let items = DockItem.ordered(order)
        HStack(spacing: compact ? 5 : 8) {
            if let pinned = DockShortcut(rawValue: shortcut) {
                Menu {
                    ForEach(DockShortcut.allCases) { action in Button(action.title, systemImage: action.icon) { shortcutAction(action) } }
                } label: { circleIcon(pinned.icon) } primaryAction: { shortcutAction(pinned) }
                .buttonStyle(.plain).accessibilityLabel(pinned.title).accessibilityIdentifier("dock-shortcut")
                .accessibilityHint("长按显示更多快捷操作")
            }
            HStack(spacing: 0) {
                ForEach(items.prefix(3)) { item in
                    Button { choose(item) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: item.icon).symbolVariant(selection == item ? .fill : .none).font(.system(size: compact ? 18 : 20, weight: .medium))
                            if !compact && !typeSize.isAccessibilitySize { Text(item.title).font(.caption2.weight(.semibold)).lineLimit(1) }
                        }.foregroundStyle(selection == item ? Color.blue : .secondary)
                            .frame(minWidth: 44, maxWidth: .infinity).frame(height: compact ? 44 : 48)
                            .background { if selection == item { Capsule().fill(.blue.opacity(0.16)).matchedGeometryEffect(id: "selection", in: highlight) } }
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("dock-" + item.rawValue)
                        .accessibilityAddTraits(selection == item ? .isSelected : [])
                        .accessibilityActions { if item == .feed { Button("刷新时间线", action: refresh) } }
                }
            }.padding(compact ? 2 : 4).coboGlass(in: Capsule())
            if let item = items.last {
                Button { choose(item) } label: { circleIcon(item.icon, selected: item == selection) }
                    .buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("dock-" + item.rawValue)
                    .accessibilityAddTraits(selection == item ? .isSelected : [])
                    .accessibilityActions { if item == .feed { Button("刷新时间线", action: refresh) } }
            }
            if compact {
                Button(action: scrollToTop) { circleIcon("arrow.up.to.line") }
                    .buttonStyle(.plain).accessibilityLabel("回到顶部").accessibilityIdentifier("dock-top")
            }
        }.frame(maxWidth: compact ? 308 : 396).padding(.horizontal, 12).padding(.vertical, compact ? 2 : 4)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: selection)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: compact)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar)
    }

    private func circleIcon(_ name: String, selected: Bool = false) -> some View {
        Image(systemName: name).symbolVariant(selected ? .fill : .none).font(.system(size: compact ? 18 : 22, weight: .medium))
            .foregroundStyle(selected ? Color.blue : .primary).frame(width: compact ? 44 : 56, height: compact ? 44 : 56)
            .background(.blue.opacity(selected ? 0.16 : 0), in: Circle())
            .coboGlass(in: Circle()).contentShape(Circle())
    }
}
