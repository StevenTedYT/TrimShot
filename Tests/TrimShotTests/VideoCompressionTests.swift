import XCTest
@testable import TrimShot

final class VideoCompressionTests: XCTestCase {
    func testOnlyStrongCompressionScalesDown() {
        let retina = CGSize(width: 3420, height: 2224)
        XCTAssertEqual(VideoCompression.off.outputSize(for: retina), retina)
        XCTAssertEqual(VideoCompression.balanced.outputSize(for: retina), retina)
        let strong = VideoCompression.strong.outputSize(for: retina)
        XCTAssertEqual(strong.width, 1920)
        XCTAssertEqual(strong.height, 1248)
    }

    func testSizesStayEvenAndSmallVideosAreKept() {
        XCTAssertEqual(VideoCompression.strong.outputSize(for: CGSize(width: 801, height: 601)),
                       CGSize(width: 800, height: 600))
        let portrait = VideoCompression.strong.outputSize(for: CGSize(width: 1800, height: 2880))
        XCTAssertEqual(portrait.height, 1920)
        XCTAssertEqual(Int(portrait.width) % 2, 0)
    }

    func testStrongerCompressionAndHEVCUseLowerBitRates() {
        let size = CGSize(width: 1920, height: 1080)
        let balanced = VideoCompression.balanced.bitRate(for: size, hevc: false)
        XCTAssertGreaterThan(balanced, VideoCompression.strong.bitRate(for: size, hevc: false))
        XCTAssertGreaterThan(balanced, VideoCompression.balanced.bitRate(for: size, hevc: true))
        XCTAssertEqual(balanced, Int(1920 * 1080 * 30 * 0.08))
    }

    func testGIFGetsSmallerAndSlowerWithCompression() {
        XCTAssertGreaterThan(VideoCompression.off.gifMaxWidth, VideoCompression.balanced.gifMaxWidth)
        XCTAssertGreaterThan(VideoCompression.balanced.gifFrameRate, VideoCompression.strong.gifFrameRate)
    }

    func testOldProjectsKeepTheirBackground() throws {
        let edits = try JSONDecoder().decode(RecordingEdits.self, from: Data(#"{"padding": 0.1}"#.utf8))
        XCTAssertTrue(edits.showsBackground)
    }
}
