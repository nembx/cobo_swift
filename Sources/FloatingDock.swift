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
    @State private var feedTapDeadline: ContinuousClock.Instant?

    private var awayFromTop: Bool { selection == .feed && feedPath.isEmpty && feedScrolled }

    var body: some View {
        TabView(selection: $selection) {
            NavRoot(path: $feedPath) { HomeScreen(refresh: $feedRefresh, scrolled: $feedScrolled, topRequest: topRequest, onBrowse: { revealed = false }) }.toolbar(.hidden, for: .tabBar).tag(DockItem.feed)
            NavRoot(path: $messagesPath) { InboxScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.messages)
            NavRoot(path: $profilePath) { AccountScreen() }.toolbar(.hidden, for: .tabBar).tag(DockItem.profile)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !showingDetail {
                FloatingDock(selection: selection, compact: awayFromTop && !revealed && feedTapDeadline == nil, expand: { revealed = true },
                             choose: choose, refresh: refreshFeed, shortcutAction: run, scrollToTop: { topRequest += 1 })
            }
        }
        .onChange(of: awayFromTop) { revealed = false }
        .task(id: feedTapDeadline) {
            guard let deadline = feedTapDeadline else { return }
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            if feedTapDeadline == deadline { feedTapDeadline = nil }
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
            if let deadline = feedTapDeadline, now < deadline { refreshFeed(); return }
            feedTapDeadline = now.advanced(by: .milliseconds(550))
        } else { feedTapDeadline = nil }
        if item == .publish {
            if client.signedIn { compose = true } else { client.loginSheet = true }
        } else { selection = item }
    }

    private func refreshFeed() {
        feedTapDeadline = nil; feedPath.removeAll(); selection = .feed; feedRefresh = UUID()
    }

    private func run(_ action: DockShortcut) {
        feedTapDeadline = nil
        switch action {
        case .discover: feedPath = [.discover]; selection = .feed
        case .saved: profilePath = [.saved]; selection = .profile
        }
    }
}

private struct FloatingDock: View {
    private enum Surface: Hashable { case navigation, trailing, shortcut }

    let selection: DockItem, compact: Bool
    let expand: () -> Void
    let choose: (DockItem) -> Void, refresh: () -> Void, shortcutAction: (DockShortcut) -> Void, scrollToTop: () -> Void
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Namespace private var surfaces

    private let buttonDiameter: CGFloat = 56
    private let compactDiameter: CGFloat = 50
    private let minimumTabHeight: CGFloat = 64
    private let spacing: CGFloat = 8
    private var settle: Animation? { reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18) }

    var body: some View {
        glassContainer { controls }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .animation(settle, value: compact)
    }

    @ViewBuilder private var controls: some View {
        let items = DockItem.ordered(order)
        let pinned = DockShortcut(rawValue: shortcut)
        ZStack {
            if compact {
                Color.clear.frame(height: minimumTabHeight)
                    .allowsHitTesting(false)
            } else {
                ZStack {
                    // Keep the backing as a plain capsule. Applying a glass effect around
                    // the UIKit representable can composite above the tab bar on iOS 26+,
                    // washing out its labels and symbols.
                    Capsule()
                        .fill(Color(uiColor: .systemBackground).opacity(0.94))
                        .overlay { Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 1) }
                    .frame(maxWidth: .infinity)
                    .frame(height: minimumTabHeight)
                    .allowsHitTesting(false)
                    NativeTabStrip(items: Array(items.prefix(3)), selection: selection, choose: choose, refresh: refresh)
                        .frame(maxWidth: .infinity)
                        .frame(height: minimumTabHeight)
                }
                .padding(.leading, pinned == nil ? 0 : buttonDiameter + spacing)
                .padding(.trailing, buttonDiameter + spacing)
            }
        }
        .overlay { sideButtons(pinned: pinned, trailing: items.last) }
        .frame(maxWidth: 396)
    }

    private func sideButtons(pinned: DockShortcut?, trailing: DockItem?) -> some View {
        HStack(spacing: 0) {
            if compact {
                Button(action: expand) {
                    surface(.navigation) {
                        Image(systemName: selection.icon).symbolVariant(.fill).font(.title3.weight(.semibold)).foregroundStyle(.blue)
                            .frame(width: compactDiameter, height: compactDiameter).contentShape(Circle())
                    }
                }.buttonStyle(.plain).accessibilityLabel("展开底栏").accessibilityIdentifier("dock-expand")
                    .accessibilityHint("在当前阅读位置展开导航按钮")
                Spacer(minLength: 0)
                Button(action: scrollToTop) {
                    surface(.trailing) { circleIcon("arrow.up.to.line", diameter: compactDiameter) }
                }.buttonStyle(.plain).accessibilityLabel("回到顶部").accessibilityIdentifier("dock-top")
            } else {
                if let pinned {
                    Menu {
                        ForEach(DockShortcut.allCases) { action in Button(action.title, systemImage: action.icon) { shortcutAction(action) } }
                    } label: {
                        surface(.shortcut) { circleIcon(pinned.icon, diameter: buttonDiameter) }
                    } primaryAction: { shortcutAction(pinned) }
                    .buttonStyle(.plain).accessibilityLabel(pinned.title).accessibilityIdentifier("dock-shortcut")
                    .accessibilityHint("长按显示更多快捷操作")
                }
                Spacer(minLength: 0)
                if let item = trailing {
                    destination(item) {
                        surface(.trailing) {
                            circleIcon(item.icon, selected: item == selection, diameter: buttonDiameter)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func glassContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *), !reduceTransparency {
            GlassEffectContainer(spacing: 0, content: content)
        } else {
            content()
        }
        #else
        content()
        #endif
    }

    @ViewBuilder private func surface<Content: View>(_ id: Surface, interactive: Bool = true, @ViewBuilder content: () -> Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *), !reduceTransparency {
            content().glassEffect(.regular.interactive(interactive && !reduceMotion), in: Capsule())
                .glassEffectID(id, in: surfaces)
                // The native tab bar is recreated when its order changes. A matched
                // geometry transition against that UIKit view can leave a stale lens over
                // the bar, so keep the navigation surface static while retaining transitions
                // for the two circular controls.
                .glassEffectTransition(reduceMotion || id == .navigation ? .identity : .matchedGeometry)
        } else {
            materialSurface(id, content: content)
        }
        #else
        materialSurface(id, content: content)
        #endif
    }

    private func materialSurface<Content: View>(_ id: Surface, content: () -> Content) -> some View {
        content().background {
            Color.clear.coboGlass(in: Capsule())
                .matchedGeometryEffect(id: id, in: surfaces)
                .allowsHitTesting(false)
        }
    }

    private func destination(_ item: DockItem, @ViewBuilder label: () -> some View) -> some View {
        let button = Button { choose(item) } label: { label() }.buttonStyle(.plain)
        return Group {
            if item == .feed {
                button.accessibilityAction(named: "刷新时间线", refresh)
            } else { button }
        }.accessibilityLabel(item.title).accessibilityIdentifier("dock-" + item.rawValue)
            .accessibilityAddTraits(selection == item ? .isSelected : [])
    }

    private func circleIcon(_ name: String, selected: Bool = false, diameter: CGFloat) -> some View {
        Image(systemName: name).symbolVariant(selected ? .fill : .none).font(.system(size: 22, weight: .medium))
            .foregroundStyle(selected ? Color.blue : .primary).frame(width: diameter, height: diameter)
            .background(.blue.opacity(selected ? 0.16 : 0), in: Circle())
            .contentShape(Circle())
    }
}

private struct NativeTabStrip: UIViewRepresentable {
    let items: [DockItem], selection: DockItem
    let choose: (DockItem) -> Void, refresh: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITabBar {
        let bar = UITabBar()
        bar.isTranslucent = true
        let appearance = UITabBarAppearance()
        appearance.configureWithTransparentBackground()
        bar.standardAppearance = appearance
        bar.scrollEdgeAppearance = appearance
        bar.delegate = context.coordinator
        return bar
    }

    func updateUIView(_ bar: UITabBar, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if coordinator.order != items {
            coordinator.order = items
            bar.items = items.map { item in
                let tab = UITabBarItem(title: item.title, image: UIImage(systemName: item.icon), selectedImage: UIImage(systemName: item.icon + ".fill"))
                tab.accessibilityIdentifier = "dock-" + item.rawValue
                if item == .feed {
                    tab.accessibilityCustomActions = [UIAccessibilityCustomAction(name: "刷新时间线") { [weak coordinator] _ in
                        coordinator?.parent.refresh(); return true
                    }]
                }
                return tab
            }
        }
        syncSelection(in: bar)
    }

    private func syncSelection(in bar: UITabBar) {
        let selected = items.firstIndex(of: selection).flatMap { bar.items?[$0] }
        if bar.selectedItem !== selected { bar.selectedItem = selected }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITabBar, context: Context) -> CGSize? {
        guard let width = proposal.width else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: height)
    }

    final class Coordinator: NSObject, UITabBarDelegate {
        var parent: NativeTabStrip
        var order: [DockItem] = []

        init(_ parent: NativeTabStrip) { self.parent = parent }

        func tabBar(_ tabBar: UITabBar, didSelect tab: UITabBarItem) {
            guard let index = tabBar.items?.firstIndex(of: tab) else { return }
            let item = order[index]
            parent.choose(item)
            if item == .publish {
                DispatchQueue.main.async { [weak self, weak tabBar] in
                    if let self, let tabBar { parent.syncSelection(in: tabBar) }
                }
            }
        }
    }
}
