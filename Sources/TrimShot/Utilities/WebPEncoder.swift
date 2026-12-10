import CoreGraphics
import Foundation

/// Lossless WebP (VP8L) encoder. ImageIO reads WebP but can't write it, so this covers export
/// without a dependency: subtract-green transform, LZ77 back-references, a colour cache and Huffman coding.
enum WebPEncoder {
    private static let maxLength = 4096
    private static let cacheBits = 10
    private static let maxDistance = 1_048_456
    private static let codeLengthOrder = [17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]

    static func encode(_ image: CGImage) -> Data? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, width <= 16384, height <= 16384, var argb = pixels(of: image) else { return nil }
        let hasAlpha = argb.contains { $0 >> 24 != 0xFF }
        for i in argb.indices {
            let p = argb[i], g = (p >> 8) & 0xFF
            argb[i] = (p & 0xFF00_FF00) | ((((p >> 16) &- g) & 0xFF) << 16) | ((p &- g) & 0xFF)
        }
        let tokens = backReferences(argb, width: width)

        var green = [Int](repeating: 0, count: 280 + (1 << cacheBits)), red = [Int](repeating: 0, count: 256)
        var blue = red, alpha = red, distance = [Int](repeating: 0, count: 40)
        for token in tokens {
            if token.length == Token.cached {
                green[280 + Int(token.value)] += 1
            } else if token.length == 0 {
                let p = token.value
                green[Int((p >> 8) & 0xFF)] += 1; red[Int((p >> 16) & 0xFF)] += 1
                blue[Int(p & 0xFF)] += 1; alpha[Int(p >> 24)] += 1
            } else {
                green[256 + prefix(Int(token.length)).code] += 1
                distance[prefix(Int(token.value)).code] += 1
            }
        }

        var bits = BitWriter()
        bits.put(0x2F, 8)
        bits.put(UInt64(width - 1), 14)
        bits.put(UInt64(height - 1), 14)
        bits.put(hasAlpha ? 1 : 0, 1)
        bits.put(0, 3)
        bits.put(1, 1); bits.put(2, 2); bits.put(0, 1)  // subtract-green transform, then no more
        bits.put(1, 1); bits.put(UInt64(cacheBits), 4)  // colour cache
        bits.put(0, 1)                                   // a single group of prefix codes
        let codes = [green, red, blue, alpha, distance].map { PrefixCode(counts: $0, writingTo: &bits) }

        for token in tokens {
            if token.length == Token.cached {
                codes[0].write(280 + Int(token.value), to: &bits)
            } else if token.length == 0 {
                let p = token.value
                codes[0].write(Int((p >> 8) & 0xFF), to: &bits)
                codes[1].write(Int((p >> 16) & 0xFF), to: &bits)
                codes[2].write(Int(p & 0xFF), to: &bits)
                codes[3].write(Int(p >> 24), to: &bits)
            } else {
                let length = prefix(Int(token.length)), dist = prefix(Int(token.value))
                codes[0].write(256 + length.code, to: &bits)
                bits.put(UInt64(length.extra), length.bits)
                codes[4].write(dist.code, to: &bits)
                bits.put(UInt64(dist.extra), dist.bits)
            }
        }

        var payload = bits.finish()
        if payload.count % 2 == 1 { payload.append(0) }
        var data = Data("RIFF".utf8)
        data.appendLE(UInt32(4 + 8 + payload.count))
        data.append(contentsOf: Array("WEBPVP8L".utf8))
        data.appendLE(UInt32(bits.byteCount))
        data.append(payload)
        return data
    }

    // MARK: - Pixels

    /// Straight (non-premultiplied) sRGB pixels as 0xAARRGGBB.
    private static func pixels(of image: CGImage) -> [UInt32]? {
        let width = image.width, height = image.height
        var buffer = [UInt32](repeating: 0, count: width * height)
        let drawn = buffer.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        for i in buffer.indices {
            let p = buffer[i], a = p >> 24
            if a == 0xFF { continue }
            if a == 0 { buffer[i] = 0; continue }
            func straight(_ c: UInt32) -> UInt32 { min(255, (c * 255 + a / 2) / a) }
            buffer[i] = (a << 24) | (straight((p >> 16) & 0xFF) << 16) | (straight((p >> 8) & 0xFF) << 8) | straight(p & 0xFF)
        }
        return buffer
    }

    // MARK: - LZ77

    /// A literal pixel (`length == 0`, `value` = pixel), a colour cache hit (`length == cached`,
    /// `value` = cache index) or a copy (`value` = distance code).
    private struct Token {
        static let cached = UInt32.max
        var value: UInt32
        var length: UInt32
    }

    static func cacheIndex(_ pixel: UInt32) -> Int {
        Int((pixel &* 0x1E35_A7BD) >> UInt32(32 - cacheBits))
    }

    private static func backReferences(_ pixels: [UInt32], width: Int) -> [Token] {
        var tokens: [Token] = []
        tokens.reserveCapacity(pixels.count / 4)
        let n = pixels.count
        let hashBits = 18
        var table = [Int32](repeating: -1, count: 1 << hashBits)
        var cache = [UInt32](repeating: 0, count: 1 << cacheBits)
        pixels.withUnsafeBufferPointer { p in
            func hash(_ i: Int) -> Int {
                let h = (p[i] &* 0x9E37_79B1) ^ (p[i + 1] &* 0x85EB_CA77) ^ (p[i + 2] &* 0xC2B2_AE3D)
                return Int(h >> UInt32(32 - hashBits))
            }
            func matchLength(_ i: Int, _ d: Int) -> Int {
                let limit = min(maxLength, n - i)
                var l = 0
                while l < limit, p[i + l] == p[i + l - d] { l += 1 }
                return l
            }
            var i = 0
            while i < n {
                var bestLength = 0, bestDistance = 0
                for d in [1, width] where d <= i {
                    let l = matchLength(i, d)
                    if l > bestLength { bestLength = l; bestDistance = d }
                }
                if i + 2 < n {
                    let h = hash(i)
                    let candidate = Int(table[h])
                    table[h] = Int32(i)
                    if candidate >= 0, i - candidate <= maxDistance, i - candidate != bestDistance {
                        let l = matchLength(i, i - candidate)
                        if l > bestLength { bestLength = l; bestDistance = i - candidate }
                    }
                }
                if bestLength >= 3 {
                    let code = bestDistance == width ? 1 : bestDistance == 1 ? 2 : bestDistance + 120
                    tokens.append(Token(value: UInt32(code), length: UInt32(bestLength)))
                    for j in stride(from: i + 1, to: min(i + bestLength, n - 2), by: 1) { table[hash(j)] = Int32(j) }
                    for j in i..<(i + bestLength) { cache[cacheIndex(p[j])] = p[j] }
                    i += bestLength
                } else {
                    let key = cacheIndex(p[i])
                    tokens.append(cache[key] == p[i] ? Token(value: UInt32(key), length: Token.cached)
                                                     : Token(value: p[i], length: 0))
                    cache[key] = p[i]
                    i += 1
                }
            }
        }
        return tokens
    }

    /// VP8L prefix coding of lengths and distance codes (values from 1).
    static func prefix(_ value: Int) -> (code: Int, bits: Int, extra: Int) {
        let d = value - 1
        if d < 4 { return (d, 0, 0) }
        let high = Int.bitWidth - 1 - d.leadingZeroBitCount
        let bits = high - 1
        return (2 * high + ((d >> bits) & 1), bits, d & ((1 << bits) - 1))
    }

    // MARK: - Huffman

    private struct PrefixCode {
        var lengths: [Int]
        var codes: [UInt32]

        init(counts: [Int], writingTo bits: inout BitWriter) {
            let used = counts.indices.filter { counts[$0] > 0 }
            if used.count <= 2, used.allSatisfy({ $0 < 256 }) {
                let symbols = used.isEmpty ? [0] : used
                bits.put(1, 1)
                bits.put(UInt64(symbols.count - 1), 1)
                if symbols[0] < 2 { bits.put(0, 1); bits.put(UInt64(symbols[0]), 1) } else { bits.put(1, 1); bits.put(UInt64(symbols[0]), 8) }
                if symbols.count == 2 { bits.put(UInt64(symbols[1]), 8) }
                lengths = [Int](repeating: 0, count: counts.count)
                if symbols.count == 2 { lengths[symbols[0]] = 1; lengths[symbols[1]] = 1 }
                codes = WebPEncoder.canonicalCodes(lengths)
                return
            }
            lengths = WebPEncoder.huffmanLengths(counts, limit: 15)
            codes = WebPEncoder.canonicalCodes(lengths)
            bits.put(0, 1)

            var tokens: [(symbol: Int, extra: Int, extraBits: Int)] = []
            var i = 0
            while i < lengths.count {
                guard lengths[i] == 0 else { tokens.append((lengths[i], 0, 0)); i += 1; continue }
                var run = 0
                while i + run < lengths.count, lengths[i + run] == 0 { run += 1 }
                i += run
                while run >= 11 { let r = min(run, 138); tokens.append((18, r - 11, 7)); run -= r }
                if run >= 3 { tokens.append((17, run - 3, 3)); run = 0 }
                tokens += Array(repeating: (0, 0, 0), count: run)
            }
            var counts19 = [Int](repeating: 0, count: 19)
            for token in tokens { counts19[token.symbol] += 1 }
            if counts19.filter({ $0 > 0 }).count < 2 { counts19[counts19[0] > 0 ? 1 : 0] += 1 }
            let lengths19 = WebPEncoder.huffmanLengths(counts19, limit: 7)
            let codes19 = WebPEncoder.canonicalCodes(lengths19)
            var count = 19
            while count > 4, lengths19[WebPEncoder.codeLengthOrder[count - 1]] == 0 { count -= 1 }
            bits.put(UInt64(count - 4), 4)
            for k in 0..<count { bits.put(UInt64(lengths19[WebPEncoder.codeLengthOrder[k]]), 3) }
            bits.put(0, 1)
            for token in tokens {
                bits.put(UInt64(codes19[token.symbol]), lengths19[token.symbol])
                bits.put(UInt64(token.extra), token.extraBits)
            }
        }

        func write(_ symbol: Int, to bits: inout BitWriter) {
            bits.put(UInt64(codes[symbol]), lengths[symbol])
        }
    }

    /// Huffman code lengths capped at `limit`, by flattening small counts until the tree fits.
    static func huffmanLengths(_ counts: [Int], limit: Int) -> [Int] {
        var lengths = [Int](repeating: 0, count: counts.count)
        let used = counts.indices.filter { counts[$0] > 0 }
        if used.count == 1 { lengths[used[0]] = 1 }
        guard used.count > 1 else { return lengths }
        var floor = 1
        while true {
            var parent = [Int](repeating: -1, count: used.count * 2)
            var queue = used.indices.map { (weight: max(counts[used[$0]], floor), node: $0) }
            queue.sort { $0.weight > $1.weight }
            var next = used.count
            while queue.count > 1 {
                let a = queue.removeLast(), b = queue.removeLast()
                parent[a.node] = next; parent[b.node] = next
                let merged = (weight: a.weight + b.weight, node: next)
                let at = queue.firstIndex { $0.weight <= merged.weight } ?? queue.count
                queue.insert(merged, at: at)
                next += 1
            }
            var depths = [Int](repeating: 0, count: next)
            for node in stride(from: next - 2, through: 0, by: -1) { depths[node] = depths[parent[node]] + 1 }
            if depths.prefix(used.count).max()! <= limit {
                for (leaf, symbol) in used.enumerated() { lengths[symbol] = depths[leaf] }
                return lengths
            }
            floor *= 2
        }
    }

    /// Canonical codes, bit-reversed because VP8L reads codes least significant bit first.
    static func canonicalCodes(_ lengths: [Int]) -> [UInt32] {
        var countPerLength = [Int](repeating: 0, count: 16)
        for l in lengths where l > 0 { countPerLength[l] += 1 }
        var nextCode = [UInt32](repeating: 0, count: 16)
        var code: UInt32 = 0
        for bits in 1...15 {
            code = (code + UInt32(countPerLength[bits - 1])) << 1
            nextCode[bits] = code
        }
        return lengths.map { l in
            guard l > 0 else { return 0 }
            let c = nextCode[l]
            nextCode[l] += 1
            var reversed: UInt32 = 0
            for b in 0..<l where c & (1 << b) != 0 { reversed |= 1 << (l - 1 - b) }
            return reversed
        }
    }
}

private struct BitWriter {
    private var bytes: [UInt8] = []
    private var accumulator: UInt64 = 0
    private var used = 0

    mutating func put(_ value: UInt64, _ count: Int) {
        guard count > 0 else { return }
        accumulator |= value << UInt64(used)
        used += count
        while used >= 8 {
            bytes.append(UInt8(accumulator & 0xFF))
            accumulator >>= 8
            used -= 8
        }
    }

    var byteCount: Int { bytes.count + (used > 0 ? 1 : 0) }

    mutating func finish() -> Data {
        if used > 0 { bytes.append(UInt8(accumulator & 0xFF)); accumulator = 0; used = 0 }
        return Data(bytes)
    }
}

private extension Data {
    mutating func appendLE(_ value: UInt32) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF), UInt8((value >> 16) & 0xFF), UInt8(value >> 24)])
    }
}
