import Foundation
import ImageIO
import Photos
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

    func saveToPhotoLibrary() async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw PhotoLibrarySaveError.accessDenied
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: self.file, options: nil)
        }
    }

    deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
}

private enum PhotoLibrarySaveError: LocalizedError {
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .accessDenied: "没有照片图库写入权限，请在系统设置中允许访问照片。"
        }
    }
}
