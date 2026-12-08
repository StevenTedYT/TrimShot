import Compression
import CoreGraphics
import Foundation

/// Shrinks screenshots by re-encoding them as 8-bit palette PNGs (like pngquant).
///
/// - Images with ≤ 256 distinct colours (most UI screenshots) are encoded **losslessly**.
/// - Otherwise colours are reduced to 256 with a median-cut over a 6-6-6-2 bit RGBA histogram.
/// Transparency is kept (tRNS chunk), and the DPI is written so Retina captures keep their point size.
enum ImageCompressor {
    struct Result {
        let data: Data
        let isLossless: Bool
        let colorCount: Int
    }

    static func palettePNG(_ image: CGImage, scale: CGFloat) -> Result? {
        let w = image.width, h = image.height
        let n = w * h
        guard n > 0 else { return nil }

        // 1. RGBA8 pixels, un-premultiplied.
        var rgba = [UInt8](repeating: 0, count: n * 4)
        let drawn = rgba.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        var pixels = [UInt32](repeating: 0, count: n)
        rgba.withUnsafeBufferPointer { src in
            pixels.withUnsafeMutableBufferPointer { dst in
                for i in 0..<n {
                    var r = UInt32(src[i * 4]), g = UInt32(src[i * 4 + 1]), b = UInt32(src[i * 4 + 2])
                    let a = UInt32(src[i * 4 + 3])
                    if a == 0 {
                        r = 0; g = 0; b = 0
                    } else if a < 255 {
                        r = min(255, r * 255 / a); g = min(255, g * 255 / a); b = min(255, b * 255 / a)
                    }
                    dst[i] = r << 24 | g << 16 | b << 8 | a
                }
            }
        }

        // 2. Lossless path: ≤ 256 distinct colours.
        var indices = [UInt8](repeating: 0, count: n)
        var palette: [UInt32] = []
        var lossless = true
        do {
            var lookup: [UInt32: UInt8] = [:]
            var lastPixel: UInt32 = 0, lastIndex: UInt8 = 0, hasLast = false
            pixels.withUnsafeBufferPointer { px in
                for i in 0..<n {
                    let p = px[i]
                    if hasLast && p == lastPixel { indices[i] = lastIndex; continue }
                    let index: UInt8
                    if let found = lookup[p] {
                        index = found
                    } else {
                        guard palette.count < 256 else { lossless = false; return }
                        index = UInt8(palette.count)
                        lookup[p] = index
                        palette.append(p)
                    }
                    indices[i] = index
                    lastPixel = p; lastIndex = index; hasLast = true
                }
            }
        }

        // 3. Lossy path: median cut.
        if !lossless {
            (palette, indices) = medianCut(pixels)
        }

        guard let png = encodePNG(width: w, height: h, palette: palette, indices: indices, scale: scale) else { return nil }
        return Result(data: png, isLossless: lossless, colorCount: palette.count)
    }

    // MARK: - Median cut

    private static func key(_ p: UInt32) -> Int {
        let r = Int(p >> 26) & 63, g = Int(p >> 18) & 63, b = Int(p >> 10) & 63, a = Int(p >> 6) & 3
        return r << 14 | g << 8 | b << 2 | a
    }

    private static func medianCut(_ pixels: [UInt32]) -> ([UInt32], [UInt8]) {
        let binCount = 1 << 20
        var counts = [Int](repeating: 0, count: binCount)
        var sums = [UInt64](repeating: 0, count: binCount * 4)
        pixels.withUnsafeBufferPointer { px in
            for p in px {
                let k = key(p)
                counts[k] += 1
                sums[k * 4] += UInt64(p >> 24)
                sums[k * 4 + 1] += UInt64((p >> 16) & 255)
                sums[k * 4 + 2] += UInt64((p >> 8) & 255)
                sums[k * 4 + 3] += UInt64(p & 255)
            }
        }
        let occupied = (0..<binCount).filter { counts[$0] > 0 }

        func component(_ k: Int, _ c: Int) -> Int {
            switch c {
            case 0: return (k >> 14) & 63
            case 1: return (k >> 8) & 63
            case 2: return (k >> 2) & 63
            default: return (k & 3) * 21 // weight alpha like a 6-bit channel
            }
        }

        var boxes: [[Int]] = [occupied]
        while boxes.count < 256 {
            // Split the box with the largest (range × population).
            var bestBox = -1, bestScore = 0, bestChannel = 0
            for (i, box) in boxes.enumerated() where box.count > 1 {
                var population = 0
                for k in box { population += counts[k] }
                for c in 0..<4 {
                    var lo = Int.max, hi = Int.min
                    for k in box { let v = component(k, c); lo = min(lo, v); hi = max(hi, v) }
                    let score = (hi - lo) * population
                    if score > bestScore { bestScore = score; bestBox = i; bestChannel = c }
                }
            }
            guard bestBox >= 0 else { break }
            let sorted = boxes[bestBox].sorted { component($0, bestChannel) < component($1, bestChannel) }
            let total = sorted.reduce(0) { $0 + counts[$1] }
            var running = 0, cut = 1
            for (i, k) in sorted.enumerated() {
                running += counts[k]
                if running * 2 >= total { cut = max(1, min(sorted.count - 1, i + 1)); break }
            }
            boxes[bestBox] = Array(sorted[..<cut])
            boxes.append(Array(sorted[cut...]))
        }

        var palette: [UInt32] = []
        var keyToIndex = [UInt8](repeating: 0, count: binCount)
        for (i, box) in boxes.enumerated() {
            var population: UInt64 = 0, r: UInt64 = 0, g: UInt64 = 0, b: UInt64 = 0, a: UInt64 = 0
            for k in box {
                population += UInt64(counts[k])
                r += sums[k * 4]; g += sums[k * 4 + 1]; b += sums[k * 4 + 2]; a += sums[k * 4 + 3]
                keyToIndex[k] = UInt8(i)
            }
            let p = max(1, population)
            palette.append(UInt32(r / p) << 24 | UInt32(g / p) << 16 | UInt32(b / p) << 8 | UInt32(a / p))
        }

        var indices = [UInt8](repeating: 0, count: pixels.count)
        pixels.withUnsafeBufferPointer { px in
            for i in 0..<px.count { indices[i] = keyToIndex[key(px[i])] }
        }
        return (palette, indices)
    }

    // MARK: - PNG writer

    private static func encodePNG(width: Int, height: Int, palette: [UInt32], indices: [UInt8], scale: CGFloat) -> Data? {
        var png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        var ihdr = Data()
        ihdr.appendBE(UInt32(width))
        ihdr.appendBE(UInt32(height))
        ihdr.append(contentsOf: [8, 3, 0, 0, 0]) // 8-bit, indexed colour
        png.appendChunk("IHDR", ihdr)

        let pixelsPerMeter = UInt32((72 * scale / 0.0254).rounded())
        var phys = Data()
        phys.appendBE(pixelsPerMeter)
        phys.appendBE(pixelsPerMeter)
        phys.append(1)
        png.appendChunk("pHYs", phys)

        var plte = Data(capacity: palette.count * 3)
        for c in palette { plte.append(contentsOf: [UInt8(c >> 24), UInt8((c >> 16) & 255), UInt8((c >> 8) & 255)]) }
        png.appendChunk("PLTE", plte)

        if let lastTranslucent = palette.lastIndex(where: { $0 & 255 < 255 }) {
            png.appendChunk("tRNS", Data(palette[...lastTranslucent].map { UInt8($0 & 255) }))
        }

        // Scanlines with filter byte 0.
        var raw = [UInt8](repeating: 0, count: height * (width + 1))
        indices.withUnsafeBufferPointer { src in
            raw.withUnsafeMutableBufferPointer { dst in
                for y in 0..<height {
                    let d = y * (width + 1) + 1, s = y * width
                    for x in 0..<width { dst[d + x] = src[s + x] }
                }
            }
        }
        guard let zlib = zlibCompress(raw) else { return nil }
        png.appendChunk("IDAT", zlib)
        png.appendChunk("IEND", Data())
        return png
    }

    private static func zlibCompress(_ input: [UInt8]) -> Data? {
        var capacity = input.count + input.count / 8 + 1024
        for _ in 0..<3 {
            var out = [UInt8](repeating: 0, count: capacity)
            let written = input.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { dst in
                    compression_encode_buffer(dst.baseAddress!, capacity, src.baseAddress!, input.count, nil, COMPRESSION_ZLIB)
                }
            }
            if written > 0 {
                var data = Data([0x78, 0x9C]) // zlib header (raw DEFLATE follows)
                data.append(contentsOf: out[..<written])
                data.appendBE(adler32(input))
                return data
            }
            capacity *= 2
        }
        return nil
    }

    private static func adler32(_ bytes: [UInt8]) -> UInt32 {
        var a: UInt32 = 1, b: UInt32 = 0
        var i = 0
        bytes.withUnsafeBufferPointer { p in
            while i < p.count {
                let end = min(i + 5552, p.count)
                while i < end { a &+= UInt32(p[i]); b &+= a; i += 1 }
                a %= 65521; b %= 65521
            }
        }
        return b << 16 | a
    }
}

private let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
    var c = UInt32(n)
    for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    return c
}

private extension Data {
    mutating func appendBE(_ v: UInt32) {
        append(contentsOf: [UInt8(v >> 24), UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)])
    }

    mutating func appendChunk(_ type: String, _ body: Data) {
        appendBE(UInt32(body.count))
        let typeBytes = Data(type.utf8)
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in typeBytes + body { crc = crcTable[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
        append(typeBytes)
        append(body)
        appendBE(crc ^ 0xFFFF_FFFF)
    }
}
