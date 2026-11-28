import Foundation
import ImageIO
import UniformTypeIdentifiers

final class OriginalImageExport: Identifiable, Sendable {
    let file: URL

    init(copying original: URL, number: Int) throws {
        guard let source = CGImageSourceCreateWithURL(original as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetStatus(source) == .statusComplete, CGImageSourceGetCount(source) > 0,
              let identifier = CGImageSourceGetType(source), let type = UTType(identifier as String),
              type.conforms(to: .image), let suffix = type.preferredFilenameExtension else { throw CocoaError(.fileReadCorruptFile) }

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cobo-export-" + UUID().uuidString, isDirectory: true)
        let destination = folder.appendingPathComponent("微博图片-\(number)").appendingPathExtension(suffix)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do { try FileManager.default.copyItem(at: original, to: destination) }
        catch { try? FileManager.default.removeItem(at: folder); throw error }
        file = destination
    }

    deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}
