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
