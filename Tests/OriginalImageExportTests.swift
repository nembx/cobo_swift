import Foundation
import XCTest
@testable import CoboNative

final class OriginalImageExportTests: XCTestCase {
    func testSavesOriginalBytesWithDetectedExtensionAndRemovesOnlyTheExportCopy() throws {
        let bytes = try XCTUnwrap(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"))
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
        try bytes.write(to: source); defer { try? FileManager.default.removeItem(at: source) }
        var export: OriginalImageExport? = try OriginalImageExport(copying: source, number: 2)
        let file = try XCTUnwrap(export?.file)
        XCTAssertEqual(file.lastPathComponent, "微博图片-2.gif")
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        export = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.deletingLastPathComponent().path))
        XCTAssertEqual(try Data(contentsOf: source), bytes)
    }

    func testRejectsAnErrorPageEvenIfItsFilenameSaysImage() throws {
        let source = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
        try Data("<html>图片不可用</html>".utf8).write(to: source); defer { try? FileManager.default.removeItem(at: source) }
        XCTAssertThrowsError(try OriginalImageExport(copying: source, number: 1))
    }
}
