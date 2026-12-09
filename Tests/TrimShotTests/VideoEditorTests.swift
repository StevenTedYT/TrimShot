import XCTest
@testable import TrimShot

final class TrimTests: XCTestCase {
    func testStartCannotPassEndMinusMinimumLength() {
        var edits = RecordingEdits()
        edits.setTrimEnd(4, duration: 10)
        edits.setTrimStart(9, duration: 10)
        XCTAssertEqual(edits.trimStart, 3.5, accuracy: 1e-9)
    }

    func testStartIsNeverNegative() {
        var edits = RecordingEdits()
        edits.setTrimStart(-2, duration: 10)
        XCTAssertEqual(edits.trimStart, 0)
    }

    func testEndCannotPassStartPlusMinimumLength() {
        var edits = RecordingEdits()
        edits.setTrimStart(3, duration: 10)
        edits.setTrimEnd(1, duration: 10)
        XCTAssertEqual(edits.end(duration: 10), 3.5, accuracy: 1e-9)
    }

    func testEndAtOrPastDurationMeansUntrimmed() {
        var edits = RecordingEdits()
        edits.setTrimEnd(6, duration: 10)
        edits.setTrimEnd(12, duration: 10)
        XCTAssertNil(edits.trimEnd)
        XCTAssertEqual(edits.end(duration: 10), 10)
    }

    func testShortClipKeepsWholeDuration() {
        var edits = RecordingEdits()
        edits.setTrimStart(1, duration: 0.3)
        edits.setTrimEnd(0, duration: 0.3)
        XCTAssertEqual(edits.trimStart, 0)
        XCTAssertEqual(edits.end(duration: 0.3), 0.3, accuracy: 1e-9)
    }

    func testEditsRoundTripThroughJSON() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var edits = RecordingEdits()
        edits.setTrimStart(1.5, duration: 10)
        edits.background = BackgroundStyle.presets[2]
        try edits.save(in: folder)
        XCTAssertEqual(RecordingEdits.load(from: folder), edits)
    }

    func testProjectNameHidesTheTrimshotExtension() {
        XCTAssertEqual(RecordingProject.name(of: URL(fileURLWithPath: "/tmp/Demo.trimshot")), "Demo")
        XCTAssertEqual(RecordingProject.name(of: URL(fileURLWithPath: "/tmp/Old Recording")), "Old Recording")
    }

    func testOnlyRecordingsInApplicationSupportAreWorkingCopies() throws {
        let copy = try RecordingProject.makeWorkingCopy(named: "Test \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: copy) }
        XCTAssertEqual(copy.pathExtension, "trimshot")
        XCTAssertTrue(RecordingProject.isWorkingCopy(copy))
        XCTAssertFalse(RecordingProject.isWorkingCopy(URL(fileURLWithPath: NSHomeDirectory() + "/Downloads/Demo.trimshot")))
    }

    func testMissingProjectFileGivesDefaults() {
        XCTAssertEqual(RecordingEdits.load(from: URL(fileURLWithPath: "/nonexistent")), RecordingEdits())
    }
}

final class CursorPathTests: XCTestCase {
    private let jump = [
        InputEvent(time: 0, kind: .move, x: 0, y: 0),
        InputEvent(time: 1, kind: .move, x: 1, y: 0.5),
    ]

    func testNoSmoothingFollowsEventsExactly() {
        let path = CursorPath(events: jump, duration: 2, smoothing: 0)
        XCTAssertEqual(path.position(at: 0.99)!.x, 0, accuracy: 1e-9)
        XCTAssertEqual(path.position(at: 1.01)!.x, 1, accuracy: 1e-9)
    }

    func testSmoothingEasesTowardTheTargetWithoutOvershoot() {
        let path = CursorPath(events: jump, duration: 3, smoothing: 0.5)
        let shortlyAfter = path.position(at: 1.05)!
        XCTAssertGreaterThan(shortlyAfter.x, 0)
        XCTAssertLessThan(shortlyAfter.x, 1)
        var previous = 0.0
        for step in stride(from: 1.0, through: 3.0, by: 0.01) {
            let x = Double(path.position(at: step)!.x)
            XCTAssertGreaterThanOrEqual(x, previous - 1e-9)
            XCTAssertLessThanOrEqual(x, 1 + 1e-9)
            previous = x
        }
        XCTAssertEqual(path.position(at: 2)!.x, 1, accuracy: 0.01)
        XCTAssertEqual(path.position(at: 2)!.y, 0.5, accuracy: 0.01)
    }

    func testMoreSmoothingIsSlower() {
        let light = CursorPath(events: jump, duration: 2, smoothing: 0.2).position(at: 1.05)!.x
        let heavy = CursorPath(events: jump, duration: 2, smoothing: 0.9).position(at: 1.05)!.x
        XCTAssertGreaterThan(light, heavy)
    }

    func testNoPositionBeforeFirstEventOrWithoutEvents() {
        let late = [InputEvent(time: 1, kind: .move, x: 0.5, y: 0.5)]
        XCTAssertNil(CursorPath(events: late, duration: 2, smoothing: 0.5).position(at: 0.5))
        XCTAssertNil(CursorPath(events: [], duration: 2, smoothing: 0.5).position(at: 1))
    }

    func testKeyEventsDoNotMoveTheCursor() {
        let events = jump + [InputEvent(time: 1.5, kind: .key, x: 0.2, y: 0.2, key: "a")]
        let path = CursorPath(events: events, duration: 3, smoothing: 0)
        XCTAssertEqual(path.position(at: 2)!.x, 1, accuracy: 1e-9)
    }
}

final class BlurRegionTests: XCTestCase {
    func testUntrackedRegionKeepsItsRect() {
        let region = BlurRegion(start: 0, end: 4, rect: CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
        XCTAssertEqual(region.rect(at: 2), CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
    }

    func testTrackedRegionInterpolatesBetweenKeys() {
        var region = BlurRegion(start: 0, end: 4)
        region.track = [TrackKey(time: 1, rect: CGRect(x: 0, y: 0, width: 0.2, height: 0.2)),
                        TrackKey(time: 3, rect: CGRect(x: 0.4, y: 0.2, width: 0.2, height: 0.4))]
        let mid = region.rect(at: 2)
        XCTAssertEqual(mid.minX, 0.2, accuracy: 1e-9)
        XCTAssertEqual(mid.minY, 0.1, accuracy: 1e-9)
        XCTAssertEqual(mid.height, 0.3, accuracy: 1e-9)
        XCTAssertEqual(region.rect(at: 0), region.track[0].rect)
        XCTAssertEqual(region.rect(at: 4), region.track[1].rect)
    }

    func testVisionRectConversionRoundTrips() {
        let rect = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.25)
        let vision = ContentTracker.visionRect(rect)
        XCTAssertEqual(vision.minY, 0.55, accuracy: 1e-9)
        let back = ContentTracker.normalizedRect(vision)
        XCTAssertEqual(back.minX, rect.minX, accuracy: 1e-9)
        XCTAssertEqual(back.minY, rect.minY, accuracy: 1e-9)
    }

    func testBlursAreSavedWithTheProject() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var edits = RecordingEdits()
        edits.blurs = [BlurRegion(start: 1, end: 3, style: .pixelate)]
        try edits.save(in: folder)
        XCTAssertEqual(RecordingEdits.load(from: folder).blurs, edits.blurs)
    }
}

final class ContentTrackerTests: XCTestCase {
    func testTrackedAreaKeepsItsSizeAndFollowsTheCentre() {
        let chosen = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.2)
        let found = CGRect(x: 0.5, y: 0.5, width: 0.05, height: 0.05)
        let moved = ContentTracker.recentred(chosen, on: found)
        XCTAssertEqual(moved.size, chosen.size)
        XCTAssertEqual(moved.midX, found.midX, accuracy: 1e-9)
        XCTAssertEqual(moved.midY, found.midY, accuracy: 1e-9)
    }
}

final class OverlappingBlurTests: XCTestCase {
    func testBlursCanBeAddedOverAnotherBlur() {
        var blurs = [BlurRegion(start: 1, end: 5)]
        XCTAssertNotNil(blurs.insertSegment(at: 2, duration: 10, length: 3) { BlurRegion(start: $0, end: $1) })
        XCTAssertEqual(blurs.count, 2)
        XCTAssertEqual(blurs.last!.end, 5)
    }

    func testBlursMoveFreelyOverEachOther() {
        var blurs = [BlurRegion(start: 1, end: 3), BlurRegion(start: 4, end: 6)]
        blurs.move(blurs[0].id, to: 3.5, duration: 10)
        XCTAssertEqual(blurs[0].start, 3.5)
        blurs.setEnd(blurs[0].id, to: 20, duration: 10)
        XCTAssertEqual(blurs[0].end, 10)
    }

    func testOverlappingBlursGetSeparateLanes() {
        let a = BlurRegion(start: 0, end: 4), b = BlurRegion(start: 2, end: 6), c = BlurRegion(start: 5, end: 8)
        let lanes = [BlurRegion].lanes(for: [a, b, c])
        XCTAssertEqual(lanes[a.id], 0)
        XCTAssertEqual(lanes[b.id], 1)
        XCTAssertEqual(lanes[c.id], 0)
    }

    func testZoomsStillRefuseOverlap() {
        var zooms = [ZoomSegment(start: 1, end: 5)]
        XCTAssertNil(zooms.insertZoom(at: 2, duration: 10))
    }
}
