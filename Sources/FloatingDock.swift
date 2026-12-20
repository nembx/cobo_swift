import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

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
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @AppStorage("dock.order") private var order = DockItem.defaultOrder
    @AppStorage("dock.shortcut") private var shortcut = ""
    @State private var selection = DockItem.feed
    @State private var feedPath: [Route] = []
    @State private var messagesPath: [Route] = []
    @State private var profilePath: [Route] = []
    @State private var discoverPath: [Route] = []
    @State private var savedPath: [Route] = []
    @State private var foregroundReload = 0
    @State private var manualRefresh = 0
    @State private var needsForegroundRefresh = false
    @State private var dockScroll = HomeDockScroll()
    @State private var feedScrolled = false
    @State private var topRequest = 0
    @State private var barMetrics = TabBarOverlayMetrics()
    @State private var feedTapDeadline: ContinuousClock.Instant?

    private var isHomeFeed: Bool { selection == .feed && feedPath.isEmpty }

    private var dockMinimizes: Bool {
        if #available(iOS 26, *) { return UIDevice.current.userInterfaceIdiom == .phone && horizontalSizeClass == .compact }
        return false
    }

    private var showFloatingTopButton: Bool {
        isHomeFeed && dockMinimizes && feedScrolled && barMetrics.isMinimized && barMetrics.diameter > 0
    }

    private var items: [DockItem] {
        let primary = DockItem.ordered(order)
        guard let shortcut = DockItem.shortcut(shortcut) else { return primary }
        return primary + [shortcut]
    }

    var body: some View {
        tabs
            .background {
                TabBarBridge(
                    isFeedSelected: selection == .feed,
                    isHomeFeed: isHomeFeed,
                    feedTabTitle: DockItem.feed.title,
                    feedTabIndex: items.firstIndex(of: .feed) ?? 0,
                    tabCount: items.count,
                    onFeedTap: handleFeedTabTap,
                    onMetricsChange: { metrics in
                        if barMetrics != metrics { barMetrics = metrics }
                    }
                )
                .allowsHitTesting(false)
            }
            .overlay {
                if #available(iOS 26, *), showFloatingTopButton {
                    GeometryReader { proxy in
                        let frame = proxy.frame(in: .global)
                        let x = frame.width - barMetrics.trailingInset - barMetrics.diameter / 2
                        let y = barMetrics.midY - frame.minY
                        FeedTopButton(diameter: barMetrics.diameter) { topRequest += 1 }
                            .position(x: x, y: y)
                    }
                    .ignoresSafeArea()
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { needsForegroundRefresh = true }
                if phase == .active { refreshVisibleHome() }
            }
            .onChange(of: isHomeFeed) {
                if !isHomeFeed {
                    dockScroll = HomeDockScroll()
                    feedTapDeadline = nil
                }
                refreshVisibleHome()
            }
            .onChange(of: selection) { _, newSelection in
                if newSelection != .feed { feedTapDeadline = nil }
            }
    }

    private func handleFeedTabTap() {
        guard isHomeFeed else {
            feedTapDeadline = nil
            return
        }
        let now = ContinuousClock.now
        if let deadline = feedTapDeadline, now < deadline {
            feedTapDeadline = nil
            manualRefresh += 1
        } else {
            feedTapDeadline = now.advanced(by: .milliseconds(550))
        }
    }

    private func refreshVisibleHome() {
        guard scenePhase == .active, isHomeFeed, needsForegroundRefresh else { return }
        needsForegroundRefresh = false
        foregroundReload += 1
    }

    @ViewBuilder private var tabs: some View {
        if #available(iOS 26, *) {
            nativeTabs
        } else {
            TabView(selection: $selection) {
                ForEach(items) { item in
                    tabContent(item).tabItem { Label(item.title, systemImage: item.icon) }.tag(item)
                }
            }
        }
    }

    @available(iOS 26, *)
    private var nativeTabs: some View {
        TabView(selection: $selection) {
            ForEach(items) { item in
                Tab(item.title, systemImage: item.icon, value: item) { tabContent(item) }
            }
        }
        .tabBarMinimizeBehavior(isHomeFeed && !dockScroll.keepsDockExpanded ? .onScrollDown : .never)
    }

    @ViewBuilder private func tabContent(_ item: DockItem) -> some View {
        switch item {
        case .messages: NavRoot(path: $messagesPath) { InboxScreen() }
        case .feed:
            NavRoot(path: $feedPath) {
                HomeScreen(foregroundReload: foregroundReload, manualRefresh: manualRefresh,
                           dockScroll: dockScroll, dockMinimizes: dockMinimizes,
                           feedScrolled: $feedScrolled, topRequest: $topRequest)
            }
        case .profile: NavRoot(path: $profilePath) { AccountScreen() }
        case .discover: NavRoot(path: $discoverPath) { DiscoverScreen() }
        case .saved: NavRoot(path: $savedPath) { LibraryScreen(saved: true) }
        }
    }
}

private struct TabBarOverlayMetrics: Equatable {
    var midY: CGFloat = 0
    var diameter: CGFloat = 0
    var trailingInset: CGFloat = 20
    var isMinimized = false
}

private struct TabBarBridge: UIViewControllerRepresentable {
    let isFeedSelected: Bool
    let isHomeFeed: Bool
    let feedTabTitle: String
    let feedTabIndex: Int
    let tabCount: Int
    let onFeedTap: () -> Void
    let onMetricsChange: (TabBarOverlayMetrics) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> ProbeController {
        let controller = ProbeController()
        controller.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.attachIfNeeded(from: $0)
            coordinator?.refreshMetrics()
        }
        return controller
    }

    func updateUIViewController(_ uiViewController: ProbeController, context: Context) {
        context.coordinator.parent = self
        context.coordinator.attachIfNeeded(from: uiViewController)
        context.coordinator.refreshMetrics()
    }

    static func dismantleUIViewController(_ uiViewController: ProbeController, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class ProbeController: UIViewController {
        var onLayout: ((UIViewController) -> Void)?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            onLayout?(self)
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            onLayout?(self)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: TabBarBridge
        private weak var tabBar: UITabBar?
        private var tapObserver: TabBarTapObserver?
        private var displayLink: CADisplayLink?
        private var lastMetrics = TabBarOverlayMetrics()

        init(_ parent: TabBarBridge) { self.parent = parent }

        func attachIfNeeded(from controller: UIViewController) {
            guard let found = findTabBar(from: controller) else { return }
            if tabBar !== found {
                detach()
                tabBar = found
                let observer = TabBarTapObserver(
                    shouldTrack: { [weak self] location in
                        self?.isLocationOnFeedTab(location) ?? false
                    },
                    onTap: { [weak self] in
                        self?.parent.onFeedTap()
                    }
                )
                observer.delegate = self
                found.addGestureRecognizer(observer)
                tapObserver = observer
                let link = CADisplayLink(target: self, selector: #selector(tick))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 60, preferred: 30)
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        }

        func detach() {
            if let tapObserver, let tabBar {
                tabBar.removeGestureRecognizer(tapObserver)
            }
            tapObserver = nil
            displayLink?.invalidate()
            displayLink = nil
            tabBar = nil
        }

        @objc private func tick() {
            refreshMetrics()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        private func isLocationOnFeedTab(_ location: CGPoint) -> Bool {
            guard parent.isFeedSelected,
                  parent.isHomeFeed,
                  let tabBar,
                  let window = tabBar.window,
                  let rect = feedTabRect(in: tabBar, window: window) else { return false }
            return rect.insetBy(dx: -8, dy: -8).contains(location)
        }

        private func feedTabRect(in tabBar: UITabBar, window: UIWindow) -> CGRect? {
            if let label = findVisibleLabel(in: tabBar, text: parent.feedTabTitle) {
                let labelRect = label.convert(label.bounds, to: window)
                if let expanded = expandedPlatterRect(in: tabBar, window: window), parent.tabCount > 0 {
                    let segmentWidth = expanded.width / CGFloat(parent.tabCount)
                    return CGRect(
                        x: labelRect.midX - segmentWidth / 2,
                        y: expanded.minY,
                        width: segmentWidth,
                        height: expanded.height
                    )
                }
                return labelRect.insetBy(dx: -24, dy: -24)
            }
            if let expanded = expandedPlatterRect(in: tabBar, window: window), parent.tabCount > 0 {
                let segmentWidth = expanded.width / CGFloat(parent.tabCount)
                return CGRect(
                    x: expanded.minX + segmentWidth * CGFloat(parent.feedTabIndex),
                    y: expanded.minY,
                    width: segmentWidth,
                    height: expanded.height
                )
            }
            if let compact = compactPillRect(in: tabBar, window: window) {
                return compact
            }
            let barRect = tabBar.convert(tabBar.bounds, to: window)
            guard barRect.width > 0, parent.tabCount > 0 else { return nil }
            let segmentWidth = barRect.width / CGFloat(parent.tabCount)
            return CGRect(
                x: barRect.minX + segmentWidth * CGFloat(parent.feedTabIndex),
                y: barRect.minY,
                width: segmentWidth,
                height: barRect.height
            )
        }

        func refreshMetrics() {
            guard let tabBar, let window = tabBar.window, !tabBar.isHidden, tabBar.alpha > 0.01 else { return }
            let barRect = tabBar.convert(tabBar.bounds, to: window)
            guard barRect.width > 0, barRect.height > 0 else { return }

            let contentRect = visibleContentBounds(in: tabBar, window: window)
            let isMinimized = !contentRect.isNull && contentRect.width < window.bounds.width * 0.3

            let metrics: TabBarOverlayMetrics
            if isMinimized {
                let pillRect = compactPillRect(in: tabBar, window: window, containing: CGPoint(x: contentRect.midX, y: contentRect.midY))
                let visualDiameter: CGFloat
                let midY: CGFloat
                let trailingInset: CGFloat
                if let pillRect {
                    visualDiameter = min(max(min(pillRect.width, pillRect.height), 44), 50)
                    midY = pillRect.midY
                    trailingInset = max(16, min(pillRect.minX, 36))
                } else {
                    visualDiameter = 49
                    midY = contentRect.midY
                    trailingInset = max(16, min(contentRect.midX - visualDiameter / 2, 36))
                }
                metrics = TabBarOverlayMetrics(
                    midY: midY.rounded(),
                    diameter: visualDiameter.rounded(),
                    trailingInset: trailingInset.rounded(),
                    isMinimized: true
                )
            } else {
                metrics = TabBarOverlayMetrics(
                    midY: barRect.midY.rounded(),
                    diameter: 49,
                    trailingInset: 24,
                    isMinimized: false
                )
            }

            if metrics != lastMetrics {
                lastMetrics = metrics
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.parent.onMetricsChange(metrics)
                }
            }
        }

        private func findTabBar(from controller: UIViewController) -> UITabBar? {
            if let bar = controller.tabBarController?.tabBar { return bar }
            if let window = controller.view.window {
                return findSubview(of: UITabBar.self, in: window)
            }
            return nil
        }

        private func findSubview<T: UIView>(of type: T.Type, in root: UIView) -> T? {
            if let match = root as? T { return match }
            for child in root.subviews {
                if let found = findSubview(of: type, in: child) { return found }
            }
            return nil
        }

        private func findVisibleLabel(in view: UIView, text: String) -> UILabel? {
            guard !view.isHidden, view.alpha > 0.1 else { return nil }
            if let label = view as? UILabel, label.text == text, label.bounds.width > 1, label.bounds.height > 1 {
                return label
            }
            for child in view.subviews {
                if let found = findVisibleLabel(in: child, text: text) { return found }
            }
            return nil
        }

        private func visibleContentBounds(in tabBar: UITabBar, window: UIWindow) -> CGRect {
            var union = CGRect.null
            let barRect = tabBar.convert(tabBar.bounds, to: window)
            collectVisibleContent(in: tabBar, window: window, barRect: barRect, into: &union)
            return union
        }

        private func collectVisibleContent(in view: UIView, window: UIWindow, barRect: CGRect, into union: inout CGRect) {
            guard !view.isHidden, view.alpha > 0.2 else { return }
            if let label = view as? UILabel, !(label.text?.isEmpty ?? true) {
                let rect = label.convert(label.bounds, to: window)
                if rect.width > 2, rect.height > 2, barRect.intersects(rect) {
                    union = union.union(rect)
                }
            } else if let imageView = view as? UIImageView, imageView.image != nil {
                let rect = imageView.convert(imageView.bounds, to: window)
                if rect.width >= 10, rect.width <= 48, rect.height >= 10, rect.height <= 48, barRect.intersects(rect) {
                    union = union.union(rect)
                }
            }
            for child in view.subviews {
                collectVisibleContent(in: child, window: window, barRect: barRect, into: &union)
            }
        }

        private func expandedPlatterRect(in tabBar: UITabBar, window: UIWindow) -> CGRect? {
            let screenWidth = window.bounds.width
            var candidates: [CGRect] = []
            collectPillCandidates(in: tabBar, window: window, screenWidth: screenWidth, into: &candidates)
            return candidates
                .filter { $0.width >= screenWidth * 0.45 && $0.height >= 44 && $0.height <= 74 }
                .max(by: { $0.width < $1.width })
        }

        private func compactPillRect(in tabBar: UITabBar, window: UIWindow, containing point: CGPoint? = nil) -> CGRect? {
            let screenWidth = window.bounds.width
            var candidates: [CGRect] = []
            collectPillCandidates(in: tabBar, window: window, screenWidth: screenWidth, into: &candidates)
            let compact = candidates.filter {
                $0.width >= 40 && $0.width <= 90 && $0.height >= 40 && $0.height <= 74 && $0.minX < screenWidth * 0.35
            }
            if let point {
                let containing = compact.filter { $0.insetBy(dx: -4, dy: -4).contains(point) }
                if let best = containing.min(by: { ($0.width * $0.height) < ($1.width * $1.height) }) {
                    return best
                }
            }
            return compact.min(by: { ($0.width * $0.height) < ($1.width * $1.height) })
        }

        private func collectPillCandidates(in view: UIView, window: UIWindow, screenWidth: CGFloat, into list: inout [CGRect]) {
            guard !view.isHidden, view.alpha > 0.05 else { return }
            let rect = view.convert(view.bounds, to: window)
            if rect.width >= 40, rect.width < screenWidth - 16, rect.height >= 40, rect.height <= 74, rect.midY > window.bounds.height * 0.7 {
                let typeName = String(describing: type(of: view))
                if typeName.contains("Platter") || typeName.contains("Backdrop") || typeName.contains("Glass") || view.layer.cornerRadius >= 18 {
                    list.append(rect)
                }
            }
            for child in view.subviews {
                collectPillCandidates(in: child, window: window, screenWidth: screenWidth, into: &list)
            }
        }
    }
}

private final class TabBarTapObserver: UIGestureRecognizer {
    private let shouldTrack: (CGPoint) -> Bool
    private let onTap: () -> Void
    private var startPoint: CGPoint?
    private var startTime: TimeInterval = 0

    init(shouldTrack: @escaping (CGPoint) -> Bool, onTap: @escaping () -> Void) {
        self.shouldTrack = shouldTrack
        self.onTap = onTap
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard touches.count == 1, let touch = touches.first, let window = view?.window else {
            startPoint = nil
            state = .failed
            return
        }
        let location = touch.location(in: window)
        if shouldTrack(location) {
            startPoint = location
            startTime = touch.timestamp
        } else {
            startPoint = nil
            state = .failed
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let startPoint, let touch = touches.first, let window = view?.window else { return }
        let current = touch.location(in: window)
        if hypot(current.x - startPoint.x, current.y - startPoint.y) > 16 {
            self.startPoint = nil
            state = .failed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        defer {
            startPoint = nil
            state = .failed
        }
        guard let startPoint, let touch = touches.first, let window = view?.window else { return }
        let endPoint = touch.location(in: window)
        let moved = hypot(endPoint.x - startPoint.x, endPoint.y - startPoint.y)
        let duration = touch.timestamp - startTime
        if moved <= 16, duration <= 0.45 {
            onTap()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        startPoint = nil
        state = .failed
    }

    override func reset() {
        super.reset()
        startPoint = nil
    }
}
