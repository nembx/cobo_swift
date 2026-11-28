import XCTest
@testable import CoboNative

final class ProfileInfoTests: XCTestCase {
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
