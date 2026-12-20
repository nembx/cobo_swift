import AVKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private struct ImageRequest: Hashable {
    let url: URL, pixels: Int
    var key: NSString { "\(pixels)|\(url.absoluteString)" as NSString }
}

actor ImagePipeline {
    static let shared = ImagePipeline()
    private final class DecodedImages: @unchecked Sendable {
        let cache = NSCache<NSString, UIImage>()
        init() { cache.totalCostLimit = 64 * 1024 * 1024 }
    }
    private struct InFlight {
        let task: Task<UIImage, Error>
        var waiters: Set<Int>
    }
    private let memory = DecodedImages()
    private let session: URLSession
    private var inFlight: [NSString: InFlight] = [:]
    private var nextWaiterID = 0

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 6; config.timeoutIntervalForRequest = 20
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 0)
        session = URLSession(configuration: config)
    }

    static func thumbnail(_ source: CGImageSource, pixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
    }

    fileprivate nonisolated func cached(_ request: ImageRequest) -> UIImage? { memory.cache.object(forKey: request.key) }

    nonisolated func cached(url: URL, pixels: Int) -> UIImage? {
        memory.cache.object(forKey: ImageRequest(url: url, pixels: pixels).key)
    }

    func image(_ url: URL, pixels: Int) async throws -> UIImage {
        let key = ImageRequest(url: url, pixels: pixels).key
        if let cached = memory.cache.object(forKey: key) { return cached }
        nextWaiterID += 1
        let waiterID = nextWaiterID
        let task: Task<UIImage, Error>
        if var existing = inFlight[key] {
            existing.waiters.insert(waiterID)
            inFlight[key] = existing
            task = existing.task
        } else {
            let session = self.session
            let memory = self.memory
            let created = Task.detached(priority: .userInitiated) {
                try await Self.loadImage(url: url, pixels: pixels, key: key, session: session, memory: memory)
            }
            inFlight[key] = InFlight(task: created, waiters: [waiterID])
            task = created
        }
        return try await withTaskCancellationHandler {
            defer { finishWaiter(key: key, waiterID: waiterID, task: task) }
            return try await task.value
        } onCancel: {
            Task { await self.finishWaiter(key: key, waiterID: waiterID, task: task) }
        }
    }

    private func finishWaiter(key: NSString, waiterID: Int, task: Task<UIImage, Error>) {
        guard var entry = inFlight[key], entry.task == task, entry.waiters.remove(waiterID) != nil else { return }
        if entry.waiters.isEmpty {
            inFlight.removeValue(forKey: key)
            entry.task.cancel()
        } else {
            inFlight[key] = entry
        }
    }

    private static func loadImage(url: URL, pixels: Int, key: NSString, session: URLSession, memory: DecodedImages) async throws -> UIImage {
        if let cached = memory.cache.object(forKey: key) { return cached }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = UITestTransport.imageData(for: url) {
            return try decode(CGImageSourceCreateWithData(fixture as CFData, nil), pixels: pixels, key: key, memory: memory)
        }
        #endif
        return try await fetchMediaFile(at: url, session: session) { local in
            if let cached = memory.cache.object(forKey: key) { return cached }
            return try decode(CGImageSourceCreateWithURL(local as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), pixels: pixels, key: key, memory: memory)
        }
    }

    func originalForExport(_ url: URL, number: Int) async throws -> OriginalImageExport {
        try await Self.fetchMediaFile(at: url, session: session) { try OriginalImageExport(copying: $0, number: number) }
    }

    func liveClip(_ url: URL) async throws -> LiveClip {
        try await Self.fetchMediaFile(at: url, referer: "https://weibo.com/", session: session) { try LiveClip(copying: $0) }
    }

    private static func fetchMediaFile<Result>(at url: URL, referer: String = "https://m.weibo.cn/", session: URLSession, read: (URL) throws -> Result) async throws -> Result {
        try Task.checkCancellation()
        if url.isFileURL { return try read(url) }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = UITestTransport.imageData(for: url) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: file) }
            try fixture.write(to: file); return try read(file)
        }
        #endif
        var request = URLRequest(url: url); request.setValue(referer, forHTTPHeaderField: "Referer")
        let (file, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw ServiceError.invalid }
        try Task.checkCancellation()
        return try read(file)
    }

    private static func decode(_ source: CGImageSource?, pixels: Int, key: NSString, memory: DecodedImages) throws -> UIImage {
        guard let source, let cg = Self.thumbnail(source, pixels: pixels) else { throw ServiceError.invalid }
        let image = UIImage(cgImage: cg); memory.cache.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        return image
    }

    func preparePhoto(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = Self.thumbnail(source, pixels: 2560), let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85) else { throw ServiceError.rejected("无法读取所选照片。") }
        return jpeg
    }
}

struct RemoteImage: View {
    let url: URL?, pixels: Int
    var symbol = "photo"
    @State private var result: (request: ImageRequest, image: UIImage?)?

    var body: some View {
        let request = url.map { ImageRequest(url: $0, pixels: pixels) }
        let matching = result?.request == request ? result : nil
        let loaded = matching?.image ?? request.flatMap(ImagePipeline.shared.cached)
        Color(uiColor: .secondarySystemFill)
            .overlay {
                if let loaded {
                    Image(uiImage: loaded).resizable().scaledToFill()
                } else {
                    Image(systemName: matching != nil && symbol == "photo" ? "photo.badge.exclamationmark" : symbol)
                        .foregroundStyle(.secondary)
                        .task(id: request) {
                            guard let request else { return }
                            if let cached = ImagePipeline.shared.cached(request) {
                                result = (request, cached)
                                return
                            }
                            do {
                                let image = try await ImagePipeline.shared.image(request.url, pixels: request.pixels)
                                try Task.checkCancellation()
                                result = (request, image)
                            } catch {
                                if !Task.isCancelled { result = (request, nil) }
                            }
                        }
                }
            }
            .clipped()
    }
}

struct MediaGallery: View {
    private enum SaveDestination: Equatable { case photos, files }
    private struct SaveRequest: Equatable {
        let index: Int
        let destination: SaveDestination
    }

    let pictures: [Picture]
    @State var selection: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat = 0
    @State private var saving: SaveRequest?
    @State private var export: OriginalImageExport?
    @State private var saveError: String?
    @State private var savedToPhotos = false

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                ZStack {
                    Color.black.ignoresSafeArea()
                    TabView(selection: $selection) {
                        ForEach(pictures.indices, id: \.self) { index in
                            ZoomPhoto(url: pictures[index].original, pixels: min(4096, max(1, Int(max(geometry.size.width, geometry.size.height) * scale * 1.5))), active: index == selection, onDrag: trackDrag, close: { dismiss() })
                                .tag(index)
                        }
                    }.tabViewStyle(.page(indexDisplayMode: .never)).ignoresSafeArea()
                        .scaleEffect(reduceMotion ? 1 : 1 - min(drag / 1600, 0.14)).offset(y: reduceMotion ? 0 : drag)
                    VStack {
                        Text("\(selection + 1) / \(pictures.count)").font(.subheadline.monospacedDigit().weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 6).background(.black.opacity(0.65), in: Capsule())
                            .accessibilityIdentifier("gallery-count")
                            .accessibilityAdjustableAction { direction in
                                if direction == .increment { selection = min(pictures.count - 1, selection + 1) }
                                else if direction == .decrement { selection = max(0, selection - 1) }
                            }
                        Spacer()
                        HStack {
                            Button { dismiss() } label: { icon("关闭", "xmark") }.coboGlass(in: Circle())
                            Spacer()
                            HStack(spacing: 4) {
                                if let url = pictures[selection].live {
                                    NavigationLink { MovieContent(url: url, isLivePhoto: true) } label: { icon("播放实况", "livephoto") }
                                }
                                if saving != nil { ProgressView().frame(width: 46, height: 46).accessibilityLabel("正在保存原图") }
                                else {
                                    Menu {
                                        Button("保存到照片", systemImage: "photo") { saving = SaveRequest(index: selection, destination: .photos) }
                                        Button("导出到文件", systemImage: "folder") { saving = SaveRequest(index: selection, destination: .files) }
                                    } label: { icon("保存原图", "square.and.arrow.down") }
                                }
                                if !pictures[selection].original.isFileURL {
                                    ShareLink(item: pictures[selection].original) { icon("分享图片链接", "square.and.arrow.up") }
                                }
                            }.disabled(saving != nil).coboGlass(in: Capsule())
                        }.buttonStyle(.plain).padding(.horizontal, 18)
                    }.foregroundStyle(.white).padding(.vertical, 8).opacity(max(0, 1 - drag / 150))
                }
            }.toolbar(.hidden, for: .navigationBar)
        }.preferredColorScheme(.dark)
        .accessibilityAction(.escape) { dismiss() }
        .sheet(item: $export) { item in ImageExportPicker(item: item) { export = nil } }
        .alert(savedToPhotos ? "已保存到照片" : "无法保存原图", isPresented: Binding(get: { savedToPhotos || saveError != nil }, set: { if !$0 { savedToPhotos = false; saveError = nil } })) { Button("好") {} } message: { Text(saveError ?? "原图已保存到系统照片图库。") }
        .onChange(of: selection) { _, _ in saving = nil }
        .task(id: saving) {
            guard let request = saving else { return }
            do {
                let item = try await ImagePipeline.shared.originalForExport(pictures[request.index].original, number: request.index + 1)
                try Task.checkCancellation()
                guard selection == request.index else { return }
                switch request.destination {
                case .photos:
                    try await item.saveToPhotoLibrary()
                    if !Task.isCancelled { savedToPhotos = true }
                case .files:
                    export = item
                }
            } catch { if !Task.isCancelled { saveError = error.localizedDescription } }
            if !Task.isCancelled { saving = nil }
        }
    }

    private func icon(_ title: String, _ name: String) -> some View {
        Image(systemName: name).font(.system(size: 19, weight: .medium)).frame(width: 46, height: 46)
            .contentShape(Rectangle()).accessibilityLabel(title)
    }

    private func trackDrag(_ distance: CGFloat) {
        if distance == 0 { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { drag = 0 } }
        else { drag = distance }
    }
}

private struct ImageExportPicker: UIViewControllerRepresentable {
    let item: OriginalImageExport
    let finished: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(item: item, finished: finished) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [item.file], asCopy: true)
        picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        // Keep the temporary source alive until the document provider confirms
        // the export. Clearing the sheet state immediately from the delegate
        // callback otherwise deallocates OriginalImageExport and removes the
        // file while some providers are still reading it.
        let item: OriginalImageExport
        let finished: () -> Void
        init(item: OriginalImageExport, finished: @escaping () -> Void) {
            self.item = item
            self.finished = finished
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finished() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finished() }
    }
}

private struct ZoomPhoto: View {
    private struct Load: Equatable { let image: ImageRequest, attempt: Int }
    let url: URL, pixels: Int, active: Bool
    let onDrag: (CGFloat) -> Void, close: () -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        PhotoCanvas(image: image, active: active, onDrag: onDrag, close: close)
            .accessibilityLabel("大图").accessibilityHint("轻点或下滑关闭，双击缩放")
            .overlay {
                if image == nil {
                    if failed { Button("图片未载入，点此重试", systemImage: "arrow.clockwise") { attempt += 1 }.buttonStyle(.bordered) }
                    else { ProgressView().tint(.white).allowsHitTesting(false) }
                }
            }
            .task(id: Load(image: ImageRequest(url: url, pixels: pixels), attempt: attempt)) { await load() }
    }

    private func load() async {
        failed = false
        do {
            let loaded = try await ImagePipeline.shared.image(url, pixels: pixels)
            try Task.checkCancellation(); image = loaded; failed = false
        } catch { if !Task.isCancelled { failed = true } }
    }
}

private struct PhotoCanvas: UIViewRepresentable {
    let image: UIImage?, active: Bool
    let onDrag: (CGFloat) -> Void, close: () -> Void
    func makeUIView(context: Context) -> Viewport { Viewport() }
    func updateUIView(_ view: Viewport, context: Context) {
        view.onDrag = onDrag; view.close = close
        if view.photo.image !== image { view.photo.image = image; view.fittedSize = .zero; view.setNeedsLayout() }
        if !active && view.zoomScale != 1 { view.setZoomScale(1, animated: false) }
    }

    final class Viewport: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        let photo = UIImageView()
        var fittedSize = CGSize.zero
        var onDrag: ((CGFloat) -> Void)?, close: (() -> Void)?
        private lazy var slide = UIPanGestureRecognizer(target: self, action: #selector(dragged(_:)))

        init() {
            super.init(frame: .zero)
            delegate = self; maximumZoomScale = 4; contentInsetAdjustmentBehavior = .never
            showsHorizontalScrollIndicator = false; showsVerticalScrollIndicator = false
            panGestureRecognizer.isEnabled = false; addSubview(photo)
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(zoomed(_:)))
            doubleTap.numberOfTapsRequired = 2; tap.require(toFail: doubleTap)
            slide.maximumNumberOfTouches = 1; slide.delegate = self
            addGestureRecognizer(tap); addGestureRecognizer(doubleTap); addGestureRecognizer(slide)
        }
        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != fittedSize, bounds.width > 0, bounds.height > 0, let image = photo.image else { return }
            fittedSize = bounds.size; setZoomScale(1, animated: false)
            let ratio = min(bounds.width / image.size.width, bounds.height / image.size.height)
            photo.frame = CGRect(origin: .zero, size: CGSize(width: image.size.width * ratio, height: image.size.height * ratio))
            contentSize = photo.frame.size; centerPhoto(); contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { centerPhoto(); panGestureRecognizer.isEnabled = zoomScale > 1.01 }
        private func centerPhoto() {
            let horizontal = max(0, (bounds.width - contentSize.width) / 2), vertical = max(0, (bounds.height - contentSize.height) / 2)
            contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
        }
        @objc private func tapped() { close?() }
        @objc private func zoomed(_ tap: UITapGestureRecognizer) {
            guard photo.image != nil else { return }
            let animated = !UIAccessibility.isReduceMotionEnabled
            if zoomScale > 1.01 { setZoomScale(1, animated: animated); return }
            let point = tap.location(in: photo), size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: animated)
        }
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === slide {
                let velocity = slide.velocity(in: window)
                return !isZooming && zoomScale <= 1.01 && velocity.y > abs(velocity.x) * 1.2
            }
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            gestureRecognizer === slide && other is UIPanGestureRecognizer
        }
        @objc private func dragged(_ pan: UIPanGestureRecognizer) {
            let distance = max(0, pan.translation(in: window).y)
            switch pan.state {
            case .changed: onDrag?(distance)
            case .ended where distance > min(120, bounds.height * 0.18) || (distance > 32 && pan.velocity(in: window).y > 850): close?()
            case .ended, .cancelled, .failed: onDrag?(0)
            default: break
            }
        }
    }
}

final class LiveClip: Sendable {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("mov")
    init(copying source: URL) throws { try FileManager.default.copyItem(at: source, to: file) }
    deinit { try? FileManager.default.removeItem(at: file) }
}

struct MovieScreen: View {
    let url: URL
    var body: some View { NavigationStack { MovieContent(url: url) } }
}

private struct MovieContent: View {
    let url: URL
    var isLivePhoto = false
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var clip: LiveClip?
    @State private var failure: String?
    @State private var attempt = 0
    var body: some View {
        Group {
            if let player { VideoPlayer(player: player) }
            else if let failure { ContentUnavailableView { Label("无法播放", systemImage: "play.slash") } description: { Text(failure) } actions: { Button("重试") { attempt += 1 } } }
            else { ProgressView("正在准备播放…") }
        }.navigationTitle(isLivePhoto ? "实况图" : "视频").navigationBarTitleDisplayMode(.inline).toolbar(.visible, for: .navigationBar)
        .toolbar { if !isLivePhoto { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } } }
        .task(id: attempt) {
            failure = nil
            do {
                if isLivePhoto {
                    let local = try await ImagePipeline.shared.liveClip(url), asset = AVURLAsset(url: local.file)
                    guard try await asset.load(.isPlayable) else { throw ServiceError.rejected("微博未返回可播放的实况视频。") }
                    try Task.checkCancellation(); clip = local; player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                } else { player = AVPlayer(url: url) }
                player?.play()
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }.onDisappear { player?.pause(); player = nil; clip = nil }
    }
}
