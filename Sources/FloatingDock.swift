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
    case refresh, discover, saved
    var id: Self { self }
    var title: String { switch self { case .refresh: "回到顶部刷新"; case .discover: "搜索与发现"; case .saved: "本地收藏" } }
    var icon: String { switch self { case .refresh: "arrow.clockwise"; case .discover: "magnifyingglass"; case .saved: "bookmark" } }
}

struct DockSettings: View {
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = DockShortcut.refresh
    var body: some View {
        List {
            Picker("左侧快捷按钮", selection: $shortcut) { ForEach(DockShortcut.allCases) { Text($0.title).tag($0) } }
            Section {
                ForEach(DockItem.ordered(order)) { item in Label(item.title, systemImage: item.icon) }
                    .onMove { offsets, target in
                        var items = DockItem.ordered(order); items.move(fromOffsets: offsets, toOffset: target)
                        order = items.map(\.rawValue).joined(separator: ",")
                    }
            } header: { Text("按钮顺序") } footer: { Text("前三项在中间胶囊，最后一项是右侧圆钮。长按左侧圆钮也能使用其他快捷操作。") }
            Button("恢复默认底栏") { order = DockItem.defaultOrder; shortcut = .refresh }
        }.environment(\.editMode, .constant(.active)).navigationTitle("自定义底栏")
    }
}

struct CoboTabShell: View {
    @Environment(Client.self) private var client
    @State private var selection = DockItem.feed
    @State private var feedPath: [Route] = []
    @State private var messagesPath: [Route] = []
    @State private var profilePath: [Route] = []
    @State private var refresh: UUID?
    @State private var compose = false

    var body: some View {
        TabView(selection: $selection) {
            NavRoot(path: $feedPath) { HomeScreen(refresh: $refresh) }.toolbar(.hidden, for: .tabBar).tag(DockItem.feed)
            NavRoot(path: $messagesPath) { InboxScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.messages)
            NavRoot(path: $profilePath) { AccountScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.profile)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { FloatingDock(selection: selection, choose: choose, shortcutAction: run) }
        .sheet(isPresented: $compose) { Composer(action: .publish) }
    }

    private func choose(_ item: DockItem) {
        if item == .publish {
            if client.signedIn { compose = true } else { client.loginSheet = true }
        } else if item == selection && item == .feed { run(.refresh) }
        else { selection = item }
    }

    private func run(_ action: DockShortcut) {
        switch action {
        case .refresh: feedPath = []; selection = .feed; refresh = UUID()
        case .discover: feedPath = [.discover]; selection = .feed
        case .saved: profilePath = [.saved]; selection = .profile
        }
    }
}

private struct FloatingDock: View {
    let selection: DockItem, choose: (DockItem) -> Void, shortcutAction: (DockShortcut) -> Void
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = DockShortcut.refresh
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Namespace private var highlight

    var body: some View {
        let items = DockItem.ordered(order)
        HStack(spacing: 8) {
            Menu {
                ForEach(DockShortcut.allCases) { action in Button(action.title, systemImage: action.icon) { shortcutAction(action) } }
            } label: { circleIcon(shortcut.icon) } primaryAction: { shortcutAction(shortcut) }
                .buttonStyle(.plain).accessibilityLabel(shortcut.title).accessibilityIdentifier("dock-shortcut")
                .accessibilityHint("长按显示更多快捷操作")
            HStack(spacing: 0) {
                ForEach(items.prefix(3)) { item in
                    Button { choose(item) } label: {
                        VStack(spacing: 2) {
                            Image(systemName: item.icon).symbolVariant(selection == item ? .fill : .none).font(.system(size: 20, weight: .medium))
                            if !typeSize.isAccessibilitySize { Text(item.title).font(.caption2.weight(.semibold)).lineLimit(1) }
                        }.foregroundStyle(selection == item ? Color.accentColor : .primary)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background { if selection == item { Capsule().fill(Color.accentColor.opacity(0.14)).matchedGeometryEffect(id: "selection", in: highlight) } }
                            .contentShape(Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("dock-" + item.rawValue)
                        .accessibilityAddTraits(selection == item ? .isSelected : [])
                }
            }.padding(4).coboGlass(in: Capsule())
            if let item = items.last {
                Button { choose(item) } label: { circleIcon(item.icon, selected: item == selection) }
                    .buttonStyle(.plain).accessibilityLabel(item.title).accessibilityIdentifier("dock-" + item.rawValue)
                    .accessibilityAddTraits(selection == item ? .isSelected : [])
            }
        }.frame(maxWidth: 396).padding(.horizontal, 12).padding(.vertical, 4)
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: selection)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar)
    }

    private func circleIcon(_ name: String, selected: Bool = false) -> some View {
        Image(systemName: name).symbolVariant(selected ? .fill : .none).font(.system(size: 22, weight: .medium))
            .foregroundStyle(selected ? Color.accentColor : .primary).frame(width: 56, height: 56)
            .coboGlass(in: Circle()).contentShape(Circle())
    }
}
