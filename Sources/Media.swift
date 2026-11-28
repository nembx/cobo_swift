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
        let local: URL
        if url.isFileURL { local = url }
        else {
            var request = URLRequest(url: url); request.setValue("https://m.weibo.cn/", forHTTPHeaderField: "Referer")
            let (file, response) = try await session.download(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw ServiceError.invalid }
            local = file
        }
        defer { if !url.isFileURL { try? FileManager.default.removeItem(at: local) } }
        try Task.checkCancellation()
        if let cached = cache.object(forKey: key) { return cached }
        return try decode(CGImageSourceCreateWithURL(local as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary), pixels: pixels, key: key)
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
    @State private var live: URL?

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
                if let url = pictures[selection].live { ToolbarItem { Button("播放实况", systemImage: "livephoto") { live = url } } }
                if !pictures[selection].original.isFileURL { ToolbarItem { ShareLink(item: pictures[selection].original) } }
            }
        }.preferredColorScheme(.dark).sheet(isPresented: Binding(get: { live != nil }, set: { if !$0 { live = nil } })) { if let live { MovieScreen(url: live) } }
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

struct MovieScreen: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    var body: some View {
        NavigationStack {
            VideoPlayer(player: player).navigationTitle("视频").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
        }.onAppear { player = AVPlayer(url: url); player?.play() }.onDisappear { player?.pause(); player = nil }
    }
}
