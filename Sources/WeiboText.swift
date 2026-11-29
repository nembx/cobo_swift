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
                .task(id: runs) {
                    let urls = Set(runs.compactMap(\.emoji))
                    images = images.filter { urls.contains($0.key) }
                    for url in urls where images[url] == nil {
                        guard !Task.isCancelled else { return }
                        if let image = try? await ImagePipeline.shared.image(url, pixels: 96), !Task.isCancelled { images[url] = image.cgImage }
                    }
                }
        } else if let openPost {
            Button(action: openPost) {
                Text(text.nonempty ?? "查看微博").lineLimit(limit).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else { Text(text).lineLimit(limit) }
    }

    private func rendered(_ runs: [Markup.Run], linkBody: Bool) -> Text {
        runs.reduce(Text(verbatim: "")) { result, run in
            if let url = run.emoji, let image = images[url], run.link == nil {
                let icon = Image(image, scale: CGFloat(image.height) / emojiSize, label: Text(run.text))
                return result + Text(icon).baselineOffset(-emojiSize * 0.12)
            }
            var part = AttributedString(run.text)
            if let link = run.link { part.link = link }
            else if linkBody { part.link = Self.bodyLink; part.foregroundColor = .primary; part.underlineStyle = Text.LineStyle(pattern: .solid, color: .clear) }
            return result + Text(part)
        }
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
