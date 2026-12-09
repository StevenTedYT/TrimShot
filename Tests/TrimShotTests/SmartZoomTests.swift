import XCTest
@testable import TrimShot

final class SmartZoomTests: XCTestCase {
    private func click(_ t: Double, _ x: Double = 0.5, _ y: Double = 0.5) -> InputEvent {
        InputEvent(time: t, kind: .down, x: x, y: y)
    }

    func testSingleClickGetsLeadInHoldAndMinimumLength() {
        let zooms = SmartZoom.segments(from: [click(5, 0.2, 0.3)], duration: 20)
        XCTAssertEqual(zooms.count, 1)
        XCTAssertEqual(zooms[0].start, 4.5, accuracy: 1e-9)
        XCTAssertEqual(zooms[0].end, 6.2, accuracy: 1e-9)
        XCTAssertEqual(zooms[0].center, CGPoint(x: 0.2, y: 0.3))
        XCTAssertEqual(zooms[0].scale, 2)
    }

    func testNearbyClicksFormOneZoomCentredOnTheirAverage() {
        let zooms = SmartZoom.segments(from: [click(1, 0.4, 0.4), click(2, 0.5, 0.5), click(3, 0.6, 0.6)], duration: 20)
        XCTAssertEqual(zooms.count, 1)
        XCTAssertEqual(zooms[0].start, 0.5, accuracy: 1e-9)
        XCTAssertEqual(zooms[0].end, 4.2, accuracy: 1e-9)
        XCTAssertEqual(zooms[0].center!.x, 0.5, accuracy: 1e-9)
    }

    func testDistantClicksInTimeAreSeparateZooms() {
        let zooms = SmartZoom.segments(from: [click(1), click(10)], duration: 20)
        XCTAssertEqual(zooms.count, 2)
    }

    func testFarApartClicksAreSeparateButCloseSegmentsMerge() {
        let zooms = SmartZoom.segments(from: [click(1, 0.1, 0.1), click(1.5, 0.9, 0.9)], duration: 20)
        XCTAssertEqual(zooms.count, 1)
        XCTAssertEqual(zooms[0].start, 0.5, accuracy: 1e-9)
    }

    func testTypingZoomsLess() {
        let keys = (0..<5).map { InputEvent(time: 2 + Double($0) * 0.2, kind: .key, x: 0.3, y: 0.3, key: "a") }
        let zooms = SmartZoom.segments(from: keys, duration: 20)
        XCTAssertEqual(zooms.count, 1)
        XCTAssertEqual(zooms[0].scale, 1.8)
    }

    func testPointerMovesAloneDoNotZoom() {
        let moves = (0..<50).map { InputEvent(time: Double($0) * 0.1, kind: .move, x: 0.5, y: 0.5) }
        XCTAssertTrue(SmartZoom.segments(from: moves, duration: 10).isEmpty)
    }

    func testZoomsStayInsideTheVideo() {
        let zooms = SmartZoom.segments(from: [click(0.1), click(9.9)], duration: 10)
        XCTAssertEqual(zooms.first!.start, 0)
        XCTAssertEqual(zooms.last!.end, 10)
        XCTAssertGreaterThanOrEqual(zooms.last!.length, SmartZoom.minimumLength - 1e-9)
    }

    func testTimelineEasesInAndOut() {
        let zoom = ZoomSegment(start: 1, end: 3, scale: 2, center: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(ZoomTimeline.state(at: 0.5, segments: [zoom], cursor: nil).scale, 1)
        XCTAssertEqual(ZoomTimeline.state(at: 1, segments: [zoom], cursor: nil).scale, 1)
        let mid = ZoomTimeline.state(at: 1.175, segments: [zoom], cursor: nil).scale
        XCTAssertGreaterThan(mid, 1)
        XCTAssertLessThan(mid, 2)
        XCTAssertEqual(ZoomTimeline.state(at: 2, segments: [zoom], cursor: nil).scale, 2)
        XCTAssertEqual(ZoomTimeline.state(at: 3, segments: [zoom], cursor: nil).scale, 1)
    }

    func testCentreIsClampedSoTheViewportStaysInFrame() {
        let zoom = ZoomSegment(start: 0, end: 4, scale: 2, center: CGPoint(x: 0.05, y: 0.95))
        let state = ZoomTimeline.state(at: 2, segments: [zoom], cursor: nil)
        XCTAssertEqual(state.center, CGPoint(x: 0.25, y: 0.75))
    }

    func testZoomWithoutCentreFollowsTheCursor() {
        let zoom = ZoomSegment(start: 0, end: 4, scale: 2)
        let state = ZoomTimeline.state(at: 2, segments: [zoom], cursor: CGPoint(x: 0.6, y: 0.4))
        XCTAssertEqual(state.center, CGPoint(x: 0.6, y: 0.4))
    }

    func testMoveIsBlockedByNeighboursAndBounds() {
        var zooms = [ZoomSegment(start: 1, end: 3), ZoomSegment(start: 5, end: 6)]
        let id = zooms[0].id
        zooms.move(id, to: 4, duration: 10)
        XCTAssertEqual(zooms[0].start, 3)
        XCTAssertEqual(zooms[0].end, 5)
        zooms.move(id, to: -2, duration: 10)
        XCTAssertEqual(zooms[0].start, 0)
    }

    func testResizeKeepsMinimumLengthAndNeighbours() {
        var zooms = [ZoomSegment(start: 1, end: 3), ZoomSegment(start: 5, end: 6)]
        let id = zooms[0].id
        zooms.setEnd(id, to: 8, duration: 10)
        XCTAssertEqual(zooms[0].end, 5)
        zooms.setStart(id, to: 4.9, duration: 10)
        XCTAssertEqual(zooms[0].start, 4.5, accuracy: 1e-9)
        zooms.setStart(id, to: -1, duration: 10)
        XCTAssertEqual(zooms[0].start, 0)
    }

    func testInsertFitsBeforeTheNextZoomAndRefusesOverlap() {
        var zooms = [ZoomSegment(start: 4, end: 6)]
        XCTAssertNotNil(zooms.insertZoom(at: 3, duration: 10))
        XCTAssertEqual(zooms.first!.end, 4)
        XCTAssertNil(zooms.insertZoom(at: 5, duration: 10))
        XCTAssertNil(zooms.insertZoom(at: 9.8, duration: 10))
    }
}

final class KeystrokeOverlayTests: XCTestCase {
    private func key(_ t: Double, _ k: String) -> InputEvent {
        InputEvent(time: t, kind: .key, x: 0, y: 0, key: k)
    }

    func testTypedCharactersAreJoined() {
        let keys = [key(1, "h"), key(1.2, "i")]
        XCTAssertEqual(KeystrokeOverlay.label(at: 1.3, keys: keys)?.text, "hi")
    }

    func testShortcutsAreSeparated() {
        let keys = [key(1, "a"), key(1.2, "⌘C"), key(1.4, "↩")]
        XCTAssertEqual(KeystrokeOverlay.label(at: 1.5, keys: keys)?.text, "a ⌘C ↩")
    }

    func testSpacesShowAsSpaces() {
        let keys = [key(1, "h"), key(1.1, "i"), key(1.2, " "), key(1.3, "y"), key(1.4, "o")]
        XCTAssertEqual(KeystrokeOverlay.label(at: 1.5, keys: keys)?.text, "hi yo")
    }

    func testOldSpaceSymbolShowsAsASpace() {
        let keys = [key(1, "a"), key(1.1, "␣"), key(1.2, "b")]
        XCTAssertEqual(KeystrokeOverlay.label(at: 1.3, keys: keys)?.text, "a b")
    }

    func testOldKeysStartANewGroup() {
        let keys = [key(1, "a"), key(5, "b")]
        XCTAssertEqual(KeystrokeOverlay.label(at: 5.1, keys: keys)?.text, "b")
    }

    func testLabelFadesThenDisappears() {
        let keys = [key(1, "a")]
        XCTAssertEqual(KeystrokeOverlay.label(at: 2, keys: keys)?.opacity, 1)
        let fading = KeystrokeOverlay.label(at: 2.65, keys: keys)!.opacity
        XCTAssertGreaterThan(fading, 0)
        XCTAssertLessThan(fading, 1)
        XCTAssertNil(KeystrokeOverlay.label(at: 3, keys: keys))
        XCTAssertNil(KeystrokeOverlay.label(at: 0.5, keys: keys))
    }
}

final class KeystrokeModeTests: XCTestCase {
    func testAllKeysKeepsEverything() {
        XCTAssertTrue(KeystrokeMode.all.includes("a"))
        XCTAssertTrue(KeystrokeMode.all.includes("⌘R"))
    }

    func testShortcutsOnlyKeepsModifiedKeys() {
        XCTAssertTrue(KeystrokeMode.shortcuts.includes("⌘R"))
        XCTAssertTrue(KeystrokeMode.shortcuts.includes("⌃⌥T"))
        XCTAssertTrue(KeystrokeMode.shortcuts.includes("⇧⌘Z"))
        XCTAssertFalse(KeystrokeMode.shortcuts.includes("a"))
        XCTAssertFalse(KeystrokeMode.shortcuts.includes("A"))
        XCTAssertFalse(KeystrokeMode.shortcuts.includes("↩"))
        XCTAssertFalse(KeystrokeMode.shortcuts.includes("⇧⇥"))
    }
}
