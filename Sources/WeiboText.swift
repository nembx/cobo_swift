import SwiftUI

struct WeiboText: View {
    let text: String, runs: [Markup.Run]?
    var limit: Int? = nil
    var openPost: (() -> Void)? = nil
    @Environment(\.navigate) private var navigate
    @ScaledMetric private var emojiSize: CGFloat = 17
    @State private var images: [URL: CGImage] = [:]
    private static let bodyLink = URL(string: "cobo:body")!

    var body: some View {
        if let runs {
            let missing = missingEmojiURLs(in: runs)
            Group {
                if let openPost, !runs.contains(where: { $0.link != nil }) {
                    Button(action: openPost) { rendered(runs, linkBody: false).contentShape(Rectangle()) }.buttonStyle(.plain)
                } else { rendered(runs, linkBody: openPost != nil) }
            }.lineLimit(limit).frame(maxWidth: .infinity, alignment: .leading)
                .environment(\.openURL, OpenURLAction { url in
                    if url == Self.bodyLink { openPost?(); return .handled }
                    if let route = Self.route(url, label: runs.first { $0.link == url }?.text ?? "") { navigate(route); return .handled }
                    return .systemAction
                })
                .background {
                    if !missing.isEmpty {
                        Color.clear.task(id: missing) {
                            let loaded = await loadEmojis(missing)
                            guard !Task.isCancelled, !loaded.isEmpty else { return }
                            images.merge(loaded) { _, new in new }
                        }
                    }
                }
        } else if let openPost {
            Button(action: openPost) {
                Text(text.nonempty ?? "查看微博").lineLimit(limit).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else { Text(text).lineLimit(limit) }
    }

    private func emojiImage(for url: URL) -> CGImage? {
        images[url] ?? ImagePipeline.shared.cached(url: url, pixels: 96)?.cgImage
    }

    private func missingEmojiURLs(in runs: [Markup.Run]) -> [URL] {
        var seen = Set<URL>()
        var missing: [URL] = []
        for run in runs where run.link == nil {
            guard let url = run.emoji, seen.insert(url).inserted, emojiImage(for: url) == nil else { continue }
            missing.append(url)
        }
        return missing
    }

    private func loadEmojis(_ urls: [URL]) async -> [URL: CGImage] {
        await withTaskGroup(of: (URL, CGImage?).self) { group in
            for url in urls {
                group.addTask {
                    let image = try? await ImagePipeline.shared.image(url, pixels: 96)
                    return (url, image?.cgImage)
                }
            }
            var loaded: [URL: CGImage] = [:]
            for await (url, cg) in group {
                if let cg { loaded[url] = cg }
            }
            return loaded
        }
    }

    private func rendered(_ runs: [Markup.Run], linkBody: Bool) -> Text {
        var result: Text?
        var pending = AttributedString()

        func flushPending() {
            guard !pending.characters.isEmpty else { return }
            let segment = Text(pending)
            result = result.map { $0 + segment } ?? segment
            pending = AttributedString()
        }

        for run in runs {
            if let url = run.emoji, run.link == nil, let image = emojiImage(for: url) {
                flushPending()
                let icon = Image(image, scale: CGFloat(image.height) / emojiSize, label: Text(run.text))
                let segment = Text(icon).baselineOffset(-emojiSize * 0.12)
                result = result.map { $0 + segment } ?? segment
            } else {
                var part = AttributedString(run.text)
                if let link = run.link {
                    part.link = link
                } else if linkBody {
                    part.link = Self.bodyLink
                    part.foregroundColor = .primary
                    part.underlineStyle = Text.LineStyle(pattern: .solid, color: .clear)
                }
                pending.append(part)
            }
        }
        flushPending()
        return result ?? Text(verbatim: "")
    }

    static func route(_ url: URL, label: String) -> Route? {
        guard ["m.weibo.cn", "weibo.com", "www.weibo.com"].contains(url.host?.lowercased()) else { return nil }
        let path = url.pathComponents
        if path.count == 3, path[1] == "u", path[2].allSatisfy(\.isNumber) {
            return .author(Author(["id": path[2], "screen_name": String(label.drop(while: { $0 == "@" }))]))
        }
        if url.path == "/search", label.hasPrefix("#"), label.hasSuffix("#") { return .search(label) }
        return nil
    }
}
