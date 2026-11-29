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
    @State private var feedRefresh: UUID?
    @State private var feedScrolled = false
    @State private var revealed = false
    @State private var topRequest = 0

    private var awayFromTop: Bool { selection == .feed && feedPath.isEmpty && feedScrolled }

    var body: some View {
        TabView(selection: $selection) {
            NavRoot(path: $feedPath) { HomeScreen(refresh: $feedRefresh, scrolled: $feedScrolled, topRequest: topRequest, onBrowse: { revealed = false }) }.toolbar(.hidden, for: .tabBar).tag(DockItem.feed)
            NavRoot(path: $messagesPath) { InboxScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.messages)
            NavRoot(path: $profilePath) { AccountScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.profile)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !showingDetail {
                FloatingDock(selection: selection, compact: awayFromTop && !revealed, expand: { revealed = true },
                             choose: choose, refresh: refreshFeed, shortcutAction: run, scrollToTop: { topRequest += 1 })
            }
        }
        .onChange(of: awayFromTop) { revealed = false }
        .sheet(isPresented: $compose) { Composer(action: .publish) }
    }

    private var showingDetail: Bool {
        let path = selection == .feed ? feedPath : selection == .profile ? profilePath : messagesPath
        switch path.last { case .post, .readingPost: return true; default: return false }
    }

    private func choose(_ item: DockItem) {
        if item == .publish {
            if client.signedIn { compose = true } else { client.loginSheet = true }
        } else { selection = item }
    }

    private func refreshFeed() {
        feedPath.removeAll(); selection = .feed; feedRefresh = UUID()
    }

    private func run(_ action: DockShortcut) {
        switch action {
        case .discover: feedPath = [.discover]; selection = .feed
        case .saved: profilePath = [.saved]; selection = .profile
        }
    }
}

private struct FloatingDock: View {
    let selection: DockItem, compact: Bool
    let expand: () -> Void
    let choose: (DockItem) -> Void, refresh: () -> Void, shortcutAction: (DockShortcut) -> Void, scrollToTop: () -> Void
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @GestureState private var dragX: CGFloat?

    private var settle: Animation? { reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18) }

    var body: some View {
        let items = DockItem.ordered(order)
        HStack(spacing: 8) {
            if !compact, let pinned = DockShortcut(rawValue: shortcut) {
                Menu {
                    ForEach(DockShortcut.allCases) { action in Button(action.title, systemImage: action.icon) { shortcutAction(action) } }
                } label: { circleIcon(pinned.icon) } primaryAction: { shortcutAction(pinned) }
                .buttonStyle(.plain).accessibilityLabel(pinned.title).accessibilityIdentifier("dock-shortcut")
                .accessibilityHint("长按显示更多快捷操作")
            }
            ZStack {
                if compact {
                    Button(action: expand) {
                        Image(systemName: "ellipsis").font(.title3.weight(.bold)).foregroundStyle(Color(uiColor: .label))
                            .frame(width: 50, height: 50).contentShape(Circle())
                    }.buttonStyle(.plain).accessibilityLabel("展开底栏").accessibilityIdentifier("dock-expand")
                        .contextMenu { Button("回到顶部", systemImage: "arrow.up.to.line", action: scrollToTop) }
                        .accessibilityHint("长按可回到顶部").accessibilityAction(named: "回到顶部", scrollToTop)
                } else {
                    tabStrip(Array(items.prefix(3))).padding(4)
                }
            }.background { Color.clear.coboGlass(in: Capsule(), interactive: !reduceMotion) }
            if !compact, let item = items.last {
                destination(item) { circleIcon(item.icon, selected: item == selection) }
            }
        }.frame(maxWidth: 396).padding(.horizontal, 12).padding(.vertical, 4)
            .animation(settle, value: compact)
            .accessibilityElement(children: .contain).accessibilityAddTraits(.isTabBar)
    }

    private func tabStrip(_ items: [DockItem]) -> some View {
        GeometryReader { geometry in
            let size = geometry.size, slot = max(1, size.width / CGFloat(items.count))
            let selectedX = items.firstIndex(of: selection).map { (CGFloat($0) + 0.5) * slot }
            let center = dragX.map { min(max(slot / 2, $0), size.width - slot / 2) } ?? selectedX
            let hovered = dragX.map { items[index(at: $0, slot: slot, count: items.count)] } ?? selection
            let lifted = dragX != nil && !reduceMotion
            ZStack(alignment: .leading) {
                if let center {
                    Capsule().fill(.blue.opacity(0.14)).frame(width: slot, height: size.height)
                        .offset(x: center - slot / 2).allowsHitTesting(false)
                }
                if let center, dragX != nil && !reduceTransparency {
                    dragLens.frame(width: slot, height: size.height)
                        .scaleEffect(x: lifted ? 1.09 : 1, y: lifted ? 1.12 : 1)
                        .offset(x: center - slot / 2).allowsHitTesting(false).accessibilityHidden(true)
                }
                HStack(spacing: 0) {
                    ForEach(items) { item in
                        destination(item) {
                            VStack(spacing: 2) {
                                Image(systemName: item.icon).symbolVariant(hovered == item ? .fill : .none).font(.system(size: 20, weight: .semibold))
                                    .scaleEffect(lifted && hovered == item ? 1.10 : 1)
                                if !typeSize.isAccessibilitySize { Text(item.title).font(.caption.weight(.semibold)).lineLimit(1) }
                            }.foregroundStyle(hovered == item ? Color.blue : Color(uiColor: .label))
                                .frame(maxWidth: .infinity).frame(height: size.height).contentShape(Rectangle())
                        }
                    }
                }
            }.contentShape(Rectangle())
                .animation(settle, value: dragX == nil)
                .animation(settle, value: selection)
                .highPriorityGesture(DragGesture(minimumDistance: 6)
                    .updating($dragX) { value, location, transaction in
                        guard abs(value.translation.width) > abs(value.translation.height) else { return }
                        transaction.animation = nil
                        location = direction == .leftToRight ? value.location.x : size.width - value.location.x
                    }.onEnded { value in
                        guard abs(value.translation.width) > abs(value.translation.height), CGRect(origin: .zero, size: size).contains(value.location) else { return }
                        let location = direction == .leftToRight ? value.location.x : size.width - value.location.x
                        choose(items[index(at: location, slot: slot, count: items.count)])
                    })
        }.frame(height: 48)
    }

    private func index(at position: CGFloat, slot: CGFloat, count: Int) -> Int {
        min(count - 1, max(0, Int(floor(position / slot))))
    }

    @ViewBuilder private var dragLens: some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            Color.clear.glassEffect(.clear.interactive(!reduceMotion), in: Capsule())
        } else { lensEdge }
        #else
        lensEdge
        #endif
    }

    private var lensEdge: some View {
        Capsule().strokeBorder(.linearGradient(colors: [.white.opacity(0.85), .blue.opacity(0.20), .white.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
    }

    private func destination(_ item: DockItem, @ViewBuilder label: () -> some View) -> some View {
        let button = Button { choose(item) } label: { label() }
        return Group {
            if item == .feed {
                button.buttonStyle(FeedTapStyle(refresh: refresh)).accessibilityAction(named: "刷新时间线", refresh)
            } else { button.buttonStyle(.plain) }
        }.accessibilityLabel(item.title).accessibilityIdentifier("dock-" + item.rawValue)
            .accessibilityAddTraits(selection == item ? .isSelected : [])
    }

    private func circleIcon(_ name: String, selected: Bool = false) -> some View {
        Image(systemName: name).symbolVariant(selected ? .fill : .none).font(.system(size: 22, weight: .medium))
            .foregroundStyle(selected ? Color.blue : .primary).frame(width: 56, height: 56)
            .background(.blue.opacity(selected ? 0.16 : 0), in: Circle())
            .coboGlass(in: Circle(), interactive: !reduceMotion).contentShape(Circle())
    }
}

private struct FeedTapStyle: PrimitiveButtonStyle {
    let refresh: () -> Void
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.gesture(TapGesture(count: 2).exclusively(before: TapGesture()).onEnded { taps in
            switch taps { case .first: refresh(); case .second: configuration.trigger() }
        }).accessibilityAction { configuration.trigger() }
    }
}
