import AppKit
import XCTest
@testable import TrimShot

@MainActor
final class EditorTests: XCTestCase {
    /// White image with two lines of black text, drawn top-left oriented.
    private func makeTextImage() -> CGImage {
        let size = CGSize(width: 900, height: 260)
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.black]
        NSAttributedString(string: "Hello world from TrimShot", attributes: attrs).draw(at: CGPoint(x: 40, y: 40))
        NSAttributedString(string: "Second line of sample text", attributes: attrs).draw(at: CGPoint(x: 40, y: 150))
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()!
    }

    private func waitForOCR(_ doc: EditorDocument) async {
        // The first Vision run loads its model, which can take a while on a cold machine.
        for _ in 0..<1200 where doc.isRecognizingText {
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertFalse(doc.isRecognizingText, "OCR did not finish")
    }

    func testOCRFindsLinesAndWords() {
        let lines = TextRecognizer.recognizeLines(in: makeTextImage())
        XCTAssertEqual(lines.count, 2)
        XCTAssertGreaterThanOrEqual(lines.first?.words.count ?? 0, 4)
        XCTAssertTrue(lines.first?.string.contains("TrimShot") ?? false)
    }

    func testHighlightSnapsToTextLine() async {
        let doc = EditorDocument(capture: CapturedImage(cgImage: makeTextImage(), scale: 1))
        await waitForOCR(doc)
        guard doc.textLines.count == 2 else { return XCTFail("expected 2 OCR lines, got \(doc.textLines.count)") }
        let line = doc.textLines[0]

        // A sloppy diagonal drag inside the first line → one straight bar aligned on the line.
        let rects = doc.highlightRects(from: CGPoint(x: 60, y: line.rect.midY - 6),
                                       to: CGPoint(x: 300, y: line.rect.midY + 8))
        XCTAssertEqual(rects.count, 1)
        XCTAssertEqual(rects[0].minY, line.rect.minY - 2, accuracy: 0.5)
        XCTAssertEqual(rects[0].height, line.rect.height + 4, accuracy: 0.5)
        // Snapped to word boundaries: starts at the first word.
        XCTAssertEqual(rects[0].minX, line.words[0].minX - 2, accuracy: 0.5)

        // Dragging from line 1 into line 2 highlights across both lines.
        let second = doc.textLines[1]
        let multi = doc.highlightRects(from: CGPoint(x: 200, y: line.rect.midY),
                                       to: CGPoint(x: 200, y: second.rect.midY))
        XCTAssertEqual(multi.count, 2)
    }

    func testCropAndFlattenProducesCroppedImage() async {
        let doc = EditorDocument(capture: CapturedImage(cgImage: makeTextImage(), scale: 1))
        doc.selectTool(.crop)
        doc.pendingCrop = CGRect(x: 10, y: 20, width: 300, height: 100)
        doc.applyCrop()
        XCTAssertEqual(doc.cropRect, CGRect(x: 10, y: 20, width: 300, height: 100))

        doc.selectTool(.arrow)
        doc.draft = doc.makeDraft(from: CGPoint(x: 20, y: 30), to: CGPoint(x: 200, y: 90), constrain: false)
        doc.commitDraft()
        doc.selectTool(.counter)
        doc.addCounter(at: CGPoint(x: 50, y: 50))
        doc.addCounter(at: CGPoint(x: 90, y: 50))
        doc.selectTool(.redact)
        doc.draft = doc.makeDraft(from: CGPoint(x: 100, y: 30), to: CGPoint(x: 250, y: 80), constrain: false)
        doc.commitDraft()
        XCTAssertEqual(doc.annotations.count, 4)

        if case .counter(_, let n, _) = doc.annotations[2].kind { XCTAssertEqual(n, 2) } else { XCTFail() }

        let output = doc.renderFlattened()
        XCTAssertEqual(output?.width, 300)
        XCTAssertEqual(output?.height, 100)

        doc.undo()
        XCTAssertEqual(doc.annotations.count, 3)
        doc.redo()
        XCTAssertEqual(doc.annotations.count, 4)
    }

    func testSwitchingToolAppliesCropAndOptionsFollowSelection() async {
        let doc = EditorDocument(capture: CapturedImage(cgImage: makeTextImage(), scale: 1))
        doc.selectTool(.crop)
        XCTAssertEqual(doc.pendingCrop, doc.fullRect, "crop starts from the whole image")
        XCTAssertEqual(doc.optionsTool, .crop)
        doc.pendingCrop = CGRect(x: 0, y: 0, width: 200, height: 80)
        doc.selectTool(.rectangle)
        XCTAssertNil(doc.pendingCrop)
        XCTAssertEqual(doc.cropRect, CGRect(x: 0, y: 0, width: 200, height: 80))
        XCTAssertEqual(doc.optionsTool, .rectangle)

        // An untouched crop frame changes nothing (no undo step).
        doc.undo()
        XCTAssertNil(doc.cropRect)
        doc.selectTool(.crop)
        doc.selectTool(.select)
        XCTAssertNil(doc.cropRect)
        XCTAssertNil(doc.optionsTool, "nothing selected → no options bar")

        doc.selectTool(.text)
        let text = doc.addText(at: CGPoint(x: 10, y: 10))
        doc.setText(text.id, string: "Hi", isNew: true)
        doc.selectTool(.select)
        doc.selectedID = text.id
        XCTAssertEqual(doc.optionsTool, .text)
        doc.setTextStyle(.background)
        XCTAssertEqual(doc.shownTextStyle, .background)
    }
}
