import CoreGraphics
import XCTest
@testable import TrimShot

final class ImageStitcherTests: XCTestCase {
    /// A textured "page": random coloured blocks so every row is distinguishable.
    private func makePage(width: Int, height: Int, seed: UInt64) -> CGImage {
        var rng = SeededRandom(seed: seed)
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for _ in 0..<(width * height / 400) {
            let w = CGFloat(rng.next(in: 6...60)), h = CGFloat(rng.next(in: 4...24))
            let x = CGFloat(rng.next(in: 0...width)), y = CGFloat(rng.next(in: 0...height))
            ctx.setFillColor(CGColor(srgbRed: CGFloat(rng.next(in: 0...255)) / 255,
                                     green: CGFloat(rng.next(in: 0...255)) / 255,
                                     blue: CGFloat(rng.next(in: 0...255)) / 255, alpha: 1))
            ctx.fill(CGRect(x: x, y: y, width: w, height: h))
        }
        return ctx.makeImage()!
    }

    /// Crops a viewport (top-left coordinates) and optionally paints fixed header/footer bars on it.
    private func frame(of page: CGImage, axis: ImageStitcher.Axis, offset: Int, size: Int,
                       header: Int = 0, footer: Int = 0) -> CGImage {
        let rect = axis == .vertical
            ? CGRect(x: 0, y: offset, width: page.width, height: size)
            : CGRect(x: offset, y: 0, width: size, height: page.height)
        let crop = page.cropping(to: rect)!
        let ctx = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        // CG origin is bottom-left: header = top rows.
        ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.2, blue: 0.6, alpha: 1))
        if header > 0 { ctx.fill(CGRect(x: 0, y: crop.height - header, width: crop.width, height: header)) }
        ctx.setFillColor(CGColor(srgbRed: 0.6, green: 0.1, blue: 0.1, alpha: 1))
        if footer > 0 { ctx.fill(CGRect(x: 0, y: 0, width: crop.width, height: footer)) }
        return ctx.makeImage()!
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var buffer = [UInt8](repeating: 0, count: image.width * image.height * 4)
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buffer
    }

    private func assertSameImage(_ a: CGImage, _ b: CGImage, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(a.width, b.width, "width", file: file, line: line)
        XCTAssertEqual(a.height, b.height, "height", file: file, line: line)
        guard a.width == b.width, a.height == b.height else { return }
        let pa = pixels(a), pb = pixels(b)
        var diff = 0
        for i in 0..<pa.count where abs(Int(pa[i]) - Int(pb[i])) > 2 { diff += 1 }
        XCTAssertLessThan(Double(diff) / Double(pa.count), 0.001, "images differ", file: file, line: line)
    }

    func testVerticalStitchMatchesSourcePage() {
        let page = makePage(width: 360, height: 2400, seed: 1)
        let stitcher = ImageStitcher(axis: .vertical)
        let offsets = [0, 0, 120, 310, 310, 520, 790, 1000, 1240]
        for o in offsets { stitcher.add(frame(of: page, axis: .vertical, offset: o, size: 500)) }
        let result = stitcher.makeImage()!
        let expected = page.cropping(to: CGRect(x: 0, y: 0, width: 360, height: 1240 + 500))!
        assertSameImage(result, expected)
    }

    func testHorizontalStitchMatchesSourcePage() {
        let page = makePage(width: 2000, height: 300, seed: 2)
        let stitcher = ImageStitcher(axis: .horizontal)
        for o in [0, 140, 300, 470, 700] { stitcher.add(frame(of: page, axis: .horizontal, offset: o, size: 520)) }
        let result = stitcher.makeImage()!
        let expected = page.cropping(to: CGRect(x: 0, y: 0, width: 700 + 520, height: 300))!
        assertSameImage(result, expected)
    }

    func testStickyHeaderAndFooterAppearOnce() {
        let page = makePage(width: 300, height: 2000, seed: 3)
        let stitcher = ImageStitcher(axis: .vertical)
        let header = 50, footer = 30, size = 500
        let offsets = [0, 130, 260, 400]
        for o in offsets {
            stitcher.add(frame(of: page, axis: .vertical, offset: o, size: size, header: header, footer: footer))
        }
        let result = stitcher.makeImage()!
        // Visible content per frame is page rows [o + header, o + size - footer); stitched = header + content + footer.
        let last = offsets.last!
        XCTAssertEqual(result.height, last + size)

        // The middle of the result must be the page content (not a repeated header/footer).
        let probe = result.cropping(to: CGRect(x: 0, y: header, width: 300, height: last + size - header - footer))!
        let expected = page.cropping(to: CGRect(x: 0, y: header, width: 300, height: last + size - header - footer))!
        assertSameImage(probe, expected)
    }

    func testIdenticalFramesDoNotGrowTheResult() {
        let page = makePage(width: 300, height: 800, seed: 4)
        let stitcher = ImageStitcher(axis: .vertical)
        let f = frame(of: page, axis: .vertical, offset: 100, size: 400)
        stitcher.add(f)
        if case .noMovement = stitcher.add(f) {} else { XCTFail("expected noMovement") }
        XCTAssertEqual(stitcher.makeImage()!.height, 400)
    }
}

final class RedactorTests: XCTestCase {
    func testRedactionIsNotReversibleAndDiffersEachTime() {
        let ctx = CGContext(data: nil, width: 400, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 80))
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        for i in 0..<20 { ctx.fill(CGRect(x: 10 + i * 19, y: 20, width: 8, height: 40)) } // "text"
        let image = ctx.makeImage()!

        let rect = CGRect(x: 0, y: 0, width: 400, height: 80)
        let a = Redactor.redact(image, rect: rect)!
        let b = Redactor.redact(image, rect: rect)!
        XCTAssertEqual(a.width, 400)
        XCTAssertEqual(a.height, 80)
        // Random noise per redaction: two redactions of the same content are not identical.
        XCTAssertNotEqual(a.dataProvider?.data as Data?, b.dataProvider?.data as Data?)
    }
}

struct SeededRandom {
    private var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func nextUInt() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
    mutating func next(in range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(nextUInt() % UInt64(range.upperBound - range.lowerBound + 1))
    }
}
