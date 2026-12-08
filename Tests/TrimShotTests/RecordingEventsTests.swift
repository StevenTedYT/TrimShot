import AppKit
import Carbon.HIToolbox
import XCTest
@testable import TrimShot

final class RecordingEventsTests: XCTestCase {
    func testNormalizedPointIsRelativeToCaptureRect() {
        let rect = CGRect(x: 100, y: 50, width: 400, height: 200)
        XCTAssertEqual(CaptureMapping.normalized(CGPoint(x: 100, y: 50), in: rect), .zero)
        XCTAssertEqual(CaptureMapping.normalized(CGPoint(x: 300, y: 150), in: rect), CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(CaptureMapping.normalized(CGPoint(x: 500, y: 250), in: rect), CGPoint(x: 1, y: 1))
    }

    func testPointsOutsideTheCaptureKeepTheirOffset() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 100)
        XCTAssertEqual(CaptureMapping.normalized(CGPoint(x: -20, y: 150), in: rect), CGPoint(x: -0.1, y: 1.5))
    }

    func testEmptyRectMapsToOrigin() {
        XCTAssertEqual(CaptureMapping.normalized(CGPoint(x: 5, y: 5), in: .zero), .zero)
    }

    func testCocoaToCoreGraphicsFlipsVertically() {
        XCTAssertEqual(CaptureMapping.cgPoint(fromCocoa: CGPoint(x: 10, y: 0), primaryHeight: 900), CGPoint(x: 10, y: 900))
        XCTAssertEqual(CaptureMapping.cgPoint(fromCocoa: CGPoint(x: 10, y: 1000), primaryHeight: 900), CGPoint(x: 10, y: -100))
    }

    func testNormalizedToPixel() {
        XCTAssertEqual(CaptureMapping.pixel(CGPoint(x: 0.25, y: 0.5), in: CGSize(width: 1920, height: 1080)),
                       CGPoint(x: 480, y: 540))
    }

    func testEventsRoundTripThroughJSON() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let events = RecordingEvents(captureRect: CGRect(x: 0, y: 0, width: 10, height: 10), events: [
            InputEvent(time: 0.5, kind: .down, x: 0.1, y: 0.2),
            InputEvent(time: 1, kind: .key, x: 0.1, y: 0.2, key: "⌘C"),
        ])
        try events.save(in: folder)
        XCTAssertEqual(try RecordingEvents.load(from: folder), events)
    }

    func testKeyLabels() {
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_ANSI_A, characters: "a", modifiers: []), "a")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_ANSI_A, characters: "A", modifiers: .shift), "A")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_ANSI_C, characters: "c", modifiers: .command), "⌘C")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_ANSI_Z, characters: "z", modifiers: [.command, .shift]), "⇧⌘Z")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_Return, characters: "\r", modifiers: []), "↩")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_Tab, characters: "\t", modifiers: .shift), "⇧⇥")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_Space, characters: " ", modifiers: []), " ")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_Space, characters: " ", modifiers: .shift), " ")
        XCTAssertEqual(KeyLabel.make(keyCode: kVK_Space, characters: " ", modifiers: .command), "⌘Space")
    }
}

final class FileNameTemplateTests: XCTestCase {
    private let date = Calendar(identifier: .gregorian).date(from: DateComponents(
        year: 2026, month: 3, day: 7, hour: 9, minute: 5, second: 4))!

    func testDefaultScreenshotName() {
        XCTAssertEqual(FileNameTemplate.render(FileNameTemplate.screenshotDefault, date: date, fallback: ""),
                       "TrimShot 2026-03-07 at 09.05.04")
    }

    func testEveryTokenIsReplaced() {
        XCTAssertEqual(FileNameTemplate.render("{year}{month}{day}-{hour}{minute}{second}", date: date, fallback: ""),
                       "20260307-090504")
    }

    func testSlashesAndColonsAreReplaced() {
        XCTAssertEqual(FileNameTemplate.render("a/b:c {date}", date: date, fallback: ""), "a-b-c 2026-03-07")
    }

    func testEmptyOrHiddenNamesFallBack() {
        XCTAssertEqual(FileNameTemplate.render("   ", date: date, fallback: "Shot {date}"), "Shot 2026-03-07")
        XCTAssertEqual(FileNameTemplate.render("..hidden", date: date, fallback: "x"), "hidden")
    }
}
