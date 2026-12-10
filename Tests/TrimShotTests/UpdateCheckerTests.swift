import XCTest
@testable import TrimShot

final class UpdateCheckerTests: XCTestCase {
    func testNewerVersionsAreDetected() {
        XCTAssertTrue(VersionNumber.isNewer("1.3.0", than: "1.2.0"))
        XCTAssertTrue(VersionNumber.isNewer("v1.10.0", than: "1.9.2"))
        XCTAssertTrue(VersionNumber.isNewer("2.0", than: "1.9.9"))
        XCTAssertTrue(VersionNumber.isNewer("1.2.1", than: "1.2"))
    }

    func testSameOrOlderVersionsAreNotUpdates() {
        XCTAssertFalse(VersionNumber.isNewer("1.2.0", than: "1.2.0"))
        XCTAssertFalse(VersionNumber.isNewer("v1.2", than: "1.2.0"))
        XCTAssertFalse(VersionNumber.isNewer("1.1.9", than: "1.2.0"))
        XCTAssertFalse(VersionNumber.isNewer("1.2.0-beta", than: "1.2.0"))
    }

    private func release(_ assets: String) throws -> Release {
        let json = """
        {"tag_name": "v1.3.0", "html_url": "https://github.com/StevenTedYT/TrimShot/releases/tag/v1.3.0",
         "assets": [\(assets)], "body": "Notes"}
        """
        return try JSONDecoder().decode(Release.self, from: Data(json.utf8))
    }

    func testReleaseIsDecodedAndTheTagLosesItsPrefix() throws {
        let r = try release("")
        XCTAssertEqual(r.version, "1.3.0")
        XCTAssertEqual(r.downloadURL.absoluteString, "https://github.com/StevenTedYT/TrimShot/releases/tag/v1.3.0")
    }

    func testDiskImageIsPreferredOverZip() throws {
        let r = try release("""
        {"name": "TrimShot.zip", "browser_download_url": "https://example.com/TrimShot.zip"},
        {"name": "TrimShot.dmg", "browser_download_url": "https://example.com/TrimShot.dmg"}
        """)
        XCTAssertEqual(r.downloadURL.lastPathComponent, "TrimShot.dmg")
    }
}
