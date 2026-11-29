import XCTest
import SwiftUI
@testable import CoboNative

final class ProfileInfoTests: XCTestCase {
    @MainActor func testReturningAvatarDisplaysCachedPixelsOnItsFirstFrame() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 24, height: 24)
        try UIGraphicsImageRenderer(size: size).pngData { context in
            UIColor.green.setFill(); context.fill(CGRect(origin: .zero, size: size))
        }.write(to: url)
        _ = try await ImagePipeline.shared.image(url, pixels: 200)
        let avatar = RemoteImage(url: url, pixels: 200, symbol: "person.fill").frame(width: 64, height: 64)
        let frame = try XCTUnwrap(ImageRenderer(content: avatar).cgImage)
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        bitmap.draw(frame, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let pixel = try XCTUnwrap(bitmap.data?.assumingMemoryBound(to: UInt8.self))
        XCTAssertGreaterThan(Int(pixel[1]) - Int(pixel[0]), 180, "离屏后重建头像的第一帧应直接显示已解码的绿色图片，而非灰色占位")
    }

    func testReadsPublicDetailsForTheRequestedAccount() throws {
        let data: JSONObject = ["idstr": "42", "screen_name": "测试作者", "avatar_hd": "https://example.invalid/avatar.png", "description": "随手记<br>第二行", "follow_count": 8, "followers_count_str": "1.2万", "statuses_count": 0]
        let profile = try XCTUnwrap(ProfileInfo(data, for: "42"))
        XCTAssertEqual(profile.author.name, "测试作者"); XCTAssertEqual(profile.author.avatar?.lastPathComponent, "avatar.png")
        XCTAssertEqual(profile.bio, "随手记\n第二行"); XCTAssertEqual(profile.friends, "8"); XCTAssertEqual(profile.fans, "1.2万"); XCTAssertEqual(profile.posts, "0")
    }

    func testRejectsAMismatchedAccountAndDoesNotInventMissingCounts() throws {
        let sparse: JSONObject = ["id": 42]
        XCTAssertNil(ProfileInfo(sparse, for: "7")); XCTAssertNil(ProfileInfo([:], for: ""))
        let profile = try XCTUnwrap(ProfileInfo(sparse, for: "42"))
        XCTAssertNil(profile.posts); XCTAssertTrue(profile.fans.isEmpty); XCTAssertTrue(profile.friends.isEmpty)
    }

    func testProfileCoverPrefersFirstUsablePhoneImage() {
        let fallback = "https://fixture.invalid/default.jpg"
        func cover(_ phone: String) -> URL? { ProfileInfo(["id": "42", "cover_image_phone": phone, "cover_image": fallback], for: "42")?.cover }
        XCTAssertEqual(cover("bad; //fixture.invalid/mobile.jpg ;https://fixture.invalid/second.jpg")?.absoluteString, "https://fixture.invalid/mobile.jpg")
        XCTAssertEqual(cover("")?.absoluteString, fallback)
    }
}
