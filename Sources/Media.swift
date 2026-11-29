import AVKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

actor ImagePipeline {
    static let shared = ImagePipeline()
    private let cache = NSCache<NSString, UIImage>()
    private let session: URLSession

    init() {
        cache.totalCostLimit = 48 * 1024 * 1024
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil; config.httpShouldSetCookies = false
        config.httpMaximumConnectionsPerHost = 4; config.timeoutIntervalForRequest = 20
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 0)
        session = URLSession(configuration: config)
    }

    static func thumbnail(_ source: CGImageSource, pixels: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels] as CFDictionary)
    }

    func image(_ url: URL, pixels: Int) async throws -> UIImage {
        let key = "\(pixels)|\(url.absoluteString)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        #if DEBUG && targetEnvironment(simulator)
        if let fixture = UITestTransport.imageData(for: url) {
            return try decode(CGImageSourceCreateWithData(fixture as CFData, nil), pixels: pixels, key: key)
        }
        #endif
        return try await withMediaFile(at: url) { local in
            if let cached = cache.object(forKey: key) { return cached }
            return try decode(CGImageSourceCreateWithURL(local as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), pixels: pixels, key: key)
        }
    }

    func originalForExport(_ url: URL, number: Int) async throws -> OriginalImageExport {
        try await withMediaFile(at: url) { try OriginalImageExport(copying: $0, number: number) }
    }

    func liveClip(_ url: URL) async throws -> LiveClip {
        try await withMediaFile(at: url, referer: "https://weibo.com/") { try LiveClip(copying: $0) }
    }

    private func withMediaFile<Result>(at url: URL, referer: String = "https://m.weibo.cn/", read: (URL) throws -> Result) async throws -> Result {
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

    private func decode(_ source: CGImageSource?, pixels: Int, key: NSString) throws -> UIImage {
        guard let source, let cg = Self.thumbnail(source, pixels: pixels) else { throw ServiceError.invalid }
        let image = UIImage(cgImage: cg); cache.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        return image
    }

    func preparePhoto(_ data: Data) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let cg = Self.thumbnail(source, pixels: 2560), let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85) else { throw ServiceError.rejected("无法读取所选照片。") }
        return jpeg
    }
}

struct RemoteImage: View {
    let url: URL?, pixels: Int
    var fit = false, symbol = "photo"
    @State private var loaded: UIImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(uiColor: .secondarySystemFill)
                if let loaded {
                    Image(uiImage: loaded).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
                } else { Image(systemName: failed ? "photo.badge.exclamationmark" : symbol).foregroundStyle(.secondary) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
        }
        .task(id: url) {
            loaded = nil; failed = false
            guard let url else { return }
            do { let result = try await ImagePipeline.shared.image(url, pixels: pixels); try Task.checkCancellation(); loaded = result }
            catch { if !Task.isCancelled { failed = true } }
        }
    }
}

struct MediaGallery: View {
    let pictures: [Picture]
    @State var selection: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @State private var saving: Int?
    @State private var export: OriginalImageExport?
    @State private var saveError: String?

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                TabView(selection: $selection) {
                    ForEach(pictures.indices, id: \.self) { index in
                        ZoomPhoto(url: pictures[index].original, pixels: min(4096, Int(max(geometry.size.width, geometry.size.height) * scale * 1.5))).tag(index)
                    }
                }.tabViewStyle(.page(indexDisplayMode: .never))
            }
            .background(Color.black).navigationTitle("\(selection + 1) / \(pictures.count)").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                ToolbarItem {
                    if saving != nil { ProgressView().accessibilityLabel("正在准备原图") }
                    else { Button("保存原图到文件", systemImage: "square.and.arrow.down") { saving = selection } }
                }
                if let url = pictures[selection].live {
                    ToolbarItem { NavigationLink { MovieContent(url: url, isLivePhoto: true) } label: { Label("播放实况", systemImage: "livephoto") }.disabled(saving != nil) }
                }
                if !pictures[selection].original.isFileURL { ToolbarItem { ShareLink(item: pictures[selection].original).disabled(saving != nil) } }
            }
        }.preferredColorScheme(.dark)
        .sheet(item: $export) { item in ImageExportPicker(item: item) { export = nil } }
        .alert("无法保存原图", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } })) { Button("好") {} } message: { Text(saveError ?? "") }
        .onChange(of: selection) { _, _ in saving = nil }
        .task(id: saving) {
            guard let index = saving else { return }
            do {
                let item = try await ImagePipeline.shared.originalForExport(pictures[index].original, number: index + 1)
                try Task.checkCancellation()
                if selection == index { export = item }
            } catch { if !Task.isCancelled { saveError = error.localizedDescription } }
            if !Task.isCancelled { saving = nil }
        }
    }
}

private struct ImageExportPicker: UIViewControllerRepresentable {
    let item: OriginalImageExport
    let finished: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator(finished: finished) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forExporting: [item.file], asCopy: true)
        picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let finished: () -> Void
        init(finished: @escaping () -> Void) { self.finished = finished }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { finished() }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { finished() }
    }
}

private struct ZoomPhoto: View {
    let url: URL, pixels: Int
    @State private var scale: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    var body: some View {
        RemoteImage(url: url, pixels: max(pixels, 1), fit: true).scaleEffect(min(4, max(1, scale * pinch)))
            .simultaneousGesture(MagnifyGesture().updating($pinch) { value, state, _ in state = value.magnification }.onEnded { scale = min(4, max(1, scale * $0.magnification)) })
            .onTapGesture(count: 2) { scale = scale == 1 ? 2 : 1 }.clipped()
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
        }.navigationTitle(isLivePhoto ? "实况图" : "视频").navigationBarTitleDisplayMode(.inline)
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
