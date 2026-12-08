import CoreGraphics
import ImageIO
import XCTest
@testable import TrimShot

final class CompressorTests: XCTestCase {
    private func context(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    private func rgba(_ image: CGImage) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buffer
    }

    private func decode(_ data: Data) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Flat UI-like image: few colours → lossless palette PNG, pixel-identical after decoding.
    func testFlatScreenshotIsLosslessAndSmaller() throws {
        let ctx = context(800, 500)
        let colors: [CGColor] = [
            CGColor(srgbRed: 0.97, green: 0.97, blue: 0.98, alpha: 1), CGColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 1),
            CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1), CGColor(srgbRed: 0.9, green: 0.3, blue: 0.3, alpha: 1),
        ]
        ctx.setFillColor(colors[0]); ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 500))
        for i in 0..<60 {
            ctx.setFillColor(colors[1 + i % 3])
            ctx.fill(CGRect(x: (i * 37) % 760, y: (i * 53) % 470, width: 40, height: 12))
        }
        let image = ctx.makeImage()!

        let result = try XCTUnwrap(ImageCompressor.palettePNG(image, scale: 2))
        XCTAssertTrue(result.isLossless)
        let decoded = try XCTUnwrap(decode(result.data))
        XCTAssertEqual(rgba(decoded), rgba(image))

        let regular = try XCTUnwrap(ImageExporter.encode(image, scale: 2, format: .png))
        XCTAssertLessThan(result.data.count, regular.count)
    }

    /// Gradient with thousands of colours → quantised to ≤ 256, still a valid PNG close to the original.
    func testGradientIsQuantisedAndDecodable() throws {
        let ctx = context(512, 256)
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  colors: [CGColor(srgbRed: 1, green: 0, blue: 0.4, alpha: 1),
                                           CGColor(srgbRed: 0, green: 0.6, blue: 1, alpha: 1)] as CFArray,
                                  locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 512, y: 256), options: [])
        let image = ctx.makeImage()!

        let result = try XCTUnwrap(ImageCompressor.palettePNG(image, scale: 1))
        XCTAssertFalse(result.isLossless)
        XCTAssertLessThanOrEqual(result.colorCount, 256)
        let decoded = try XCTUnwrap(decode(result.data))
        XCTAssertEqual(decoded.width, 512)
        let a = rgba(decoded), b = rgba(image)
        var total = 0
        for i in 0..<a.count { total += abs(Int(a[i]) - Int(b[i])) }
        XCTAssertLessThan(Double(total) / Double(a.count), 6, "mean error per channel too high")
    }

    func testTransparencyIsKept() throws {
        let ctx = context(100, 100)
        ctx.clear(CGRect(x: 0, y: 0, width: 100, height: 100))
        ctx.setFillColor(CGColor(srgbRed: 0, green: 0.5, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 10, y: 10, width: 80, height: 80))
        let image = ctx.makeImage()!
        let result = try XCTUnwrap(ImageCompressor.palettePNG(image, scale: 1))
        let decoded = try XCTUnwrap(decode(result.data))
        let px = rgba(decoded)
        XCTAssertEqual(px[3], 0, "corner must stay transparent")
        XCTAssertEqual(px[(50 * 100 + 50) * 4 + 3], 255, "centre must stay opaque")
    }
}

@MainActor
final class EditorHandlesTests: XCTestCase {
    func testResizeRectAndArrowEndpoint() {
        var rect = Annotation(kind: .rectangle(CGRect(x: 10, y: 10, width: 100, height: 50)), color: .red, lineWidth: 4)
        XCTAssertEqual(rect.handles.count, 4)
        let anchor = rect.handles[0] // top-left stays, drag bottom-right
        rect.setRect(CGRect(corner: anchor, CGPoint(x: 200, y: 120)))
        XCTAssertEqual(rect.bounds, CGRect(x: 10, y: 10, width: 190, height: 110))

        var arrow = Annotation(kind: .arrow(.zero, CGPoint(x: 50, y: 50)), color: .red, lineWidth: 4)
        arrow.setEndpoint(1, to: CGPoint(x: 80, y: 20))
        if case .arrow(_, let end) = arrow.kind { XCTAssertEqual(end, CGPoint(x: 80, y: 20)) } else { XCTFail() }
    }

    func testMosaicHasHardEdgedCells() throws {
        let ctx = CGContext(data: nil, width: 300, height: 45, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 300, height: 45))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        for i in 0..<30 { ctx.fill(CGRect(x: i * 10, y: 10, width: 5, height: 25)) }
        let image = ctx.makeImage()!
        let mosaic = try XCTUnwrap(Redactor.redact(image, rect: CGRect(x: 0, y: 0, width: 300, height: 45)))
        XCTAssertEqual(mosaic.width, 300)
        // Inside one cell (block = 15 px here) all pixels are identical.
        let block = Int(Redactor.blockSize(for: CGRect(x: 0, y: 0, width: 300, height: 45)))
        XCTAssertEqual(block, 15)
        var buffer = [UInt8](repeating: 0, count: 300 * 45 * 4)
        buffer.withUnsafeMutableBytes { raw in
            let c = CGContext(data: raw.baseAddress, width: 300, height: 45, bitsPerComponent: 8, bytesPerRow: 1200,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(mosaic, in: CGRect(x: 0, y: 0, width: 300, height: 45))
        }
        let first = Array(buffer[0..<4])
        for y in 0..<(block - 1) {
            for x in 0..<(block - 1) {
                let i = (y * 300 + x) * 4
                XCTAssertEqual(Array(buffer[i..<i + 4]), first)
            }
        }
    }
}

final class HotKeyTests: XCTestCase {
    func testCarbonModifiersAndCodableRoundTrip() throws {
        let hotKey = HotKey.commandShift(21, "4")
        XCTAssertEqual(hotKey.display, "⇧⌘4")
        XCTAssertEqual(hotKey.carbonModifiers, UInt32(0x0100 | 0x0200)) // cmdKey | shiftKey
        XCTAssertEqual(hotKey.keyEquivalent, "4")
        let data = try JSONEncoder().encode([CaptureAction.area.rawValue: hotKey])
        let decoded = try JSONDecoder().decode([String: HotKey].self, from: data)
        XCTAssertEqual(decoded[CaptureAction.area.rawValue], hotKey)
        XCTAssertEqual(HotKey.optionShift(20, "3").display, "⌥⇧3")
        XCTAssertEqual(HotKey(keyCode: 96, modifiers: [], key: "F5").keyEquivalent, "")
    }
}
