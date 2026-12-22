import CoreGraphics
import ImageIO
import XCTest
@testable import TrimShot

final class WebPEncoderTests: XCTestCase {
    private func image(width: Int, height: Int, _ pixel: (Int, Int) -> UInt32) -> CGImage {
        var buffer = [UInt32](repeating: 0, count: width * height)
        for y in 0..<height { for x in 0..<width { buffer[y * width + x] = pixel(x, y) } }
        let data = buffer.withUnsafeBytes { Data($0) }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue
                           | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)!
    }

    private func pixels(_ image: CGImage) -> [UInt32] {
        var buffer = [UInt32](repeating: 0, count: image.width * image.height)
        buffer.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                        | CGBitmapInfo.byteOrder32Little.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return buffer
    }

    private func roundTrip(_ original: CGImage, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
        let data = try XCTUnwrap(WebPEncoder.encode(original), file: file, line: line)
        XCTAssertEqual(String(decoding: data.prefix(4), as: UTF8.self), "RIFF", file: file, line: line)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil), file: file, line: line)
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil), "ImageIO can't decode it",
                                    file: file, line: line)
        XCTAssertEqual(decoded.width, original.width, file: file, line: line)
        XCTAssertEqual(decoded.height, original.height, file: file, line: line)
        XCTAssertEqual(pixels(decoded), pixels(original), file: file, line: line)
        return data
    }

    func testScreenshotLikeImageIsLosslessAndSmall() throws {
        // Flat areas, repeated rows, a few colours: what screenshots look like.
        let original = image(width: 640, height: 400) { x, y in
            if y < 40 { return 0xFFEC_ECEC }
            if (x / 40 + y / 40) % 2 == 0 { return 0xFF33_66CC }
            return x % 7 == 0 ? 0xFF11_1111 : 0xFFFF_FFFF
        }
        let data = try roundTrip(original)
        XCTAssertLessThan(data.count, 640 * 400 / 50)
    }

    func testNoisyImageWithTransparencyIsLossless() throws {
        var seed: UInt32 = 42
        let original = image(width: 97, height: 61) { x, _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            if x < 10 { return 0 }
            return 0xFF00_0000 | (seed >> 8)
        }
        _ = try roundTrip(original)
    }

    func testOnePixelAndOneColourImages() throws {
        _ = try roundTrip(image(width: 1, height: 1) { _, _ in 0xFF12_3456 })
        _ = try roundTrip(image(width: 300, height: 2) { _, _ in 0xFFFF_FFFF })
        _ = try roundTrip(image(width: 1, height: 50) { _, y in y % 2 == 0 ? 0xFF00_0000 : 0xFFFF_FFFF })
    }

    func testLengthAndDistancePrefixes() {
        XCTAssertEqual(WebPEncoder.prefix(1).code, 0)
        XCTAssertEqual(WebPEncoder.prefix(4).code, 3)
        XCTAssertEqual(WebPEncoder.prefix(5).code, 4)
        XCTAssertEqual(WebPEncoder.prefix(7).code, 5)
        XCTAssertEqual(WebPEncoder.prefix(4096).code, 23)
    }

    func testHuffmanLengthsRespectTheLimit() {
        let counts = (0..<40).map { 1 << min($0, 30) }
        XCTAssertLessThanOrEqual(WebPEncoder.huffmanLengths(counts, limit: 15).max()!, 15)
    }
}
