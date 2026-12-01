#if DEBUG && targetEnvironment(simulator)
import Foundation
import WebKit

final class UITestTransport: URLProtocol {
    private static let lock = NSLock()
    private static var served: Set<String> = []
    private static let responses: [String: Data]? = {
        guard let bytes = ProcessInfo.processInfo.environment["COBO_UI_RESPONSES"]?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([String: Data].self, from: bytes)
    }()

    @MainActor static func clientForTests() -> Client? {
        guard responses != nil else { return nil }
        let run = ProcessInfo.processInfo.environment["COBO_UI_STORAGE"].flatMap(UUID.init(uuidString:)) ?? UUID()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(run.uuidString)
        return Client(webStore: .nonPersistent(), defaults: UserDefaults(suiteName: run.uuidString)!, disk: LibraryDisk(folder: folder.appendingPathComponent("library")), snapshots: FeedCache(folder: folder.appendingPathComponent("feeds"))) {
            let config = URLSessionConfiguration.ephemeral; config.protocolClasses = [UITestTransport.self]
            return WeiboAPI(configuration: config)
        }
    }

    static func imageData(for url: URL) -> Data? { url.host == "fixture.invalid" ? responses?[url.path] : nil }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url else { return }
        let data: Data? = Self.lock.withLock {
            if let next = Self.responses?[url.path + "#refresh"], !Self.served.insert(url.path).inserted { return next }
            return Self.responses?[url.path]
        }
        guard let data else { client?.urlProtocol(self, didFailWithError: URLError(.resourceUnavailable)); return }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data); client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
#endif
