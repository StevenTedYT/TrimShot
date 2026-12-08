import CoreGraphics
import Foundation

/// Stitches consecutive frames of a scrolling region into one long image.
///
/// For every new frame it finds how far the content moved (the "shift") by matching a textured
/// band of the previous frame inside the new one. Rows that stay identical at the top/bottom of both
/// frames (sticky headers / footers) are detected so they are not repeated in the result.
/// Works on either axis: horizontal frames are handled as transposed luminance buffers.
final class ImageStitcher {
    enum Axis: Hashable {
        case vertical
        case horizontal
    }

    enum Status {
        case started
        case appended(Int)
        case noMovement
        case lostTrack
        case tooLong
    }

    let axis: Axis
    let maxLength: Int

    private(set) var frameCount = 0
    private var lastImage: CGImage?
    private var lastLuma: Luma?
    private var pieces: [CGImage] = []
    private var piecesLength = 0
    /// Index (along the axis, in `lastImage`) where already-stitched content ends.
    private var endPointer = 0

    init(axis: Axis, maxLength: Int = 40_000) {
        self.axis = axis
        self.maxLength = maxLength
    }

    /// Current length of the stitched result in pixels.
    var totalLength: Int {
        guard let lastLuma else { return 0 }
        if pieces.isEmpty { return lastLuma.length }
        return piecesLength + (lastLuma.length - endPointer)
    }

    @discardableResult
    func add(_ image: CGImage) -> Status {
        guard let luma = Luma(image: image, axis: axis) else { return .lostTrack }

        guard let prev = lastLuma, let prevImage = lastImage else {
            lastImage = image
            lastLuma = luma
            frameCount = 1
            return .started
        }
        guard prev.length == luma.length, prev.breadth == luma.breadth else { return .lostTrack }
        guard totalLength < maxLength else { return .tooLong }

        let L = luma.length
        let footer = Self.fixedRun(prev, luma, fromEnd: true)
        let header = Self.fixedRun(prev, luma, fromEnd: false)
        guard let shift = Self.findShift(prev: prev, cur: luma, header: header, footer: footer) else {
            return .lostTrack
        }
        guard shift > 0 else { return .noMovement }

        if pieces.isEmpty {
            // Commit the first frame, minus its sticky footer (appended once at the very end).
            if let first = copyStrip(prevImage, from: 0, length: L - footer) {
                pieces.append(first)
                piecesLength += L - footer
            }
            endPointer = L - footer
        }

        let from = max(header, endPointer - shift)
        let to = L - footer
        if to > from, let strip = copyStrip(image, from: from, length: to - from) {
            pieces.append(strip)
            piecesLength += to - from
        }
        endPointer = to
        lastImage = image
        lastLuma = luma
        frameCount += 1
        return .appended(shift)
    }

    func makeImage() -> CGImage? {
        guard let lastImage, let lastLuma else { return nil }
        if pieces.isEmpty { return lastImage }

        var parts = pieces
        let L = lastLuma.length
        if L > endPointer, let tail = copyStrip(lastImage, from: endPointer, length: L - endPointer) {
            parts.append(tail)
        }

        let total = parts.reduce(0) { $0 + (axis == .vertical ? $1.height : $1.width) }
        let width = axis == .vertical ? lastImage.width : total
        let height = axis == .vertical ? total : lastImage.height
        guard let ctx = Self.makeContext(width: width, height: height, colorSpace: lastImage.colorSpace) else { return nil }

        var offset = 0
        for part in parts {
            if axis == .vertical {
                ctx.draw(part, in: CGRect(x: 0, y: total - offset - part.height, width: part.width, height: part.height))
                offset += part.height
            } else {
                ctx.draw(part, in: CGRect(x: offset, y: 0, width: part.width, height: part.height))
                offset += part.width
            }
        }
        return ctx.makeImage()
    }

    // MARK: - Strips

    /// Deep-copies a strip so the full frame can be released.
    private func copyStrip(_ image: CGImage, from: Int, length: Int) -> CGImage? {
        guard length > 0 else { return nil }
        let rect = axis == .vertical
            ? CGRect(x: 0, y: from, width: image.width, height: length)
            : CGRect(x: from, y: 0, width: length, height: image.height)
        guard let cropped = image.cropping(to: rect),
              let ctx = Self.makeContext(width: cropped.width, height: cropped.height, colorSpace: image.colorSpace)
        else { return nil }
        ctx.draw(cropped, in: CGRect(x: 0, y: 0, width: cropped.width, height: cropped.height))
        return ctx.makeImage()
    }

    private static func makeContext(width: Int, height: Int, colorSpace: CGColorSpace?) -> CGContext? {
        let space = (colorSpace?.model == .rgb ? colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)!
        return CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                         bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    // MARK: - Matching

    /// Luminance samples laid out as `length` lines (along the scroll axis) of `breadth` samples.
    struct Luma {
        let length: Int
        let breadth: Int
        let data: [UInt8]

        init?(image: CGImage, axis: Axis) {
            let w = image.width, h = image.height
            guard w > 8, h > 8 else { return nil }
            var gray = [UInt8](repeating: 0, count: w * h)
            let ok = gray.withUnsafeMutableBytes { buffer -> Bool in
                guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
                ctx.interpolationQuality = .none
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            guard ok else { return nil }

            let maxSamples = 320
            if axis == .vertical {
                let b = min(w, maxSamples)
                let cols = (0..<b).map { $0 * w / b }
                var out = [UInt8](repeating: 0, count: h * b)
                for y in 0..<h {
                    let row = y * w, dst = y * b
                    for j in 0..<b { out[dst + j] = gray[row + cols[j]] }
                }
                length = h
                breadth = b
                data = out
            } else {
                let b = min(h, maxSamples)
                let rows = (0..<b).map { $0 * h / b }
                var out = [UInt8](repeating: 0, count: w * b)
                for x in 0..<w {
                    let dst = x * b
                    for j in 0..<b { out[dst + j] = gray[rows[j] * w + x] }
                }
                length = w
                breadth = b
                data = out
            }
        }
    }

    /// Number of identical lines at the start (or end) of both frames, capped at 35 %.
    private static func fixedRun(_ a: Luma, _ b: Luma, fromEnd: Bool) -> Int {
        let L = a.length, B = a.breadth
        let limit = L * 35 / 100
        var n = 0
        a.data.withUnsafeBufferPointer { pa in
            b.data.withUnsafeBufferPointer { pb in
                while n < limit {
                    let line = fromEnd ? L - 1 - n : n
                    let base = line * B
                    var diff = 0
                    for k in 0..<B { diff += abs(Int(pa[base + k]) - Int(pb[base + k])) }
                    if diff > B { break } // mean difference > 1 level
                    n += 1
                }
            }
        }
        return n
    }

    /// How many lines the content moved between `prev` and `cur` (>= 0), or nil if no confident match.
    private static func findShift(prev: Luma, cur: Luma, header: Int, footer: Int) -> Int? {
        let L = prev.length, B = prev.breadth
        let usableEnd = L - footer
        let usable = usableEnd - header
        let bandH = max(12, min(120, usable / 6))
        guard usable > bandH * 2 else { return 0 } // nearly everything is fixed: nothing moved

        // Use the lowest well-textured band: the lower it sits, the larger the scroll we can detect
        // (content moving up by `s` lines puts band row `b` at `b - s` in the new frame).
        let lowStart = header + usable / 3
        let lowEnd = usableEnd - bandH
        guard lowEnd >= lowStart else { return nil }
        var bandStart = lowEnd
        var bestVariance = -1.0
        prev.data.withUnsafeBufferPointer { p in
            for b in stride(from: lowEnd, through: lowStart, by: -max(1, bandH / 3)) {
                var sum = 0.0, sumSq = 0.0
                let start = b * B, n = bandH * B
                for k in stride(from: 0, to: n, by: 3) {
                    let v = Double(p[start + k])
                    sum += v
                    sumSq += v * v
                }
                let count = Double((n + 2) / 3)
                let mean = sum / count
                let variance = sumSq / count - mean * mean
                if variance > 150 { // textured enough: take the lowest one
                    bestVariance = variance
                    bandStart = b
                    break
                }
                if variance > bestVariance {
                    bestVariance = variance
                    bandStart = b
                }
            }
        }
        guard bestVariance > 6 else { return nil } // featureless band: can't tell how far we moved

        let n = bandH * B
        var bestShift = -1
        var bestCost = Int.max
        prev.data.withUnsafeBufferPointer { p in
            cur.data.withUnsafeBufferPointer { c in
                let pBase = bandStart * B
                for s in 0...bandStart {
                    let cBase = (bandStart - s) * B
                    var cost = 0
                    var k = 0
                    while k < n {
                        cost &+= abs(Int(p[pBase + k]) - Int(c[cBase + k]))
                        if cost >= bestCost { break }
                        k += 1
                    }
                    if cost < bestCost {
                        bestCost = cost
                        bestShift = s
                        if cost == 0 { break }
                    }
                }
            }
        }
        guard bestShift >= 0 else { return nil }
        let meanDiff = Double(bestCost) / Double(n)
        return meanDiff < 6 ? bestShift : nil
    }
}
