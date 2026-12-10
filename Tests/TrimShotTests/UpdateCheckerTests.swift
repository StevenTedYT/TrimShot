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

    func testVersionIsReadFromInfoPlist() throws {
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "1.3.0", "CFBundleVersion": "4"], format: .xml, options: 0)
        XCTAssertEqual(RemoteVersion.parse(infoPlist: plist), "1.3.0")
    }

    func testUnreadableInfoPlistGivesNoVersion() {
        XCTAssertNil(RemoteVersion.parse(infoPlist: Data("404: Not Found".utf8)))
    }

    func testTheProjectInfoPlistHasAVersion() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Resources/Info.plist")
        XCTAssertNotNil(RemoteVersion.parse(infoPlist: try Data(contentsOf: url)))
    }
}
