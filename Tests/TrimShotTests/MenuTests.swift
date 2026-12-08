import AppKit
import XCTest
@testable import TrimShot

@MainActor
final class MenuTests: XCTestCase {
    private func installMenu() -> NSMenu {
        _ = NSApplication.shared
        MainMenuBuilder.install(appTarget: AppDelegate())
        return NSApp.mainMenu!
    }

    func testMenusFollowHIGOrder() {
        let titles = installMenu().items.map(\.title)
        XCTAssertEqual(titles, ["", "File", "Edit", "View", "Capture", "Image", "Tools", "Window", "Help"])
    }

    func testEveryToolIsInTheToolsMenu() throws {
        let tools = try XCTUnwrap(installMenu().items.first { $0.title == "Tools" }?.submenu)
        let listed = tools.items.compactMap { $0.representedObject as? String }
        XCTAssertEqual(Set(listed), Set(EditorTool.allCases.map(\.rawValue)))
    }

    /// A bare letter must reach the canvas or a text field, not be swallowed by the Tools menu.
    func testToolsMenuDoesNotHandleBareLetters() throws {
        let tools = try XCTUnwrap(installMenu().items.first { $0.title == "Tools" }?.submenu)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15))
        XCTAssertFalse(tools.performKeyEquivalent(with: event))
    }

    func testUndoStepsAreNamed() {
        let image = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let doc = EditorDocument(capture: CapturedImage(cgImage: image, scale: 1))
        doc.addCounter(at: CGPoint(x: 10, y: 10))
        XCTAssertEqual(doc.undoActionName, EditorTool.counter.title)
        doc.undo()
        XCTAssertNil(doc.undoActionName)
        XCTAssertEqual(doc.redoActionName, EditorTool.counter.title)
    }
}
