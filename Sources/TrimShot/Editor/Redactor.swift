import CoreGraphics

/// Irreversible mosaic redaction.
///
/// The region is reduced to a coarse grid of averaged colours and every cell gets random noise
/// before being blown up as hard-edged squares. The output only carries a few noisy averages,
/// so de-pixelation attacks (which rely on deterministic pixelation) can't recover the content,
/// and the export contains no trace of the original pixels.
enum Redactor {
    static func pixelRect(for rect: CGRect, imageSize: CGSize) -> CGRect {
        rect.standardized.integral.intersection(CGRect(origin: .zero, size: imageSize))
    }

    /// Mosaic cell size: about 3 rows on a single text line, at most ~18 cells on the long side.
    static func blockSize(for r: CGRect) -> CGFloat {
        max(8, min(min(r.width, r.height) / 3, max(r.width, r.height) / 18))
    }

    static func redact(_ image: CGImage, rect: CGRect) -> CGImage? {
        let r = pixelRect(for: rect, imageSize: CGSize(width: image.width, height: image.height))
        guard r.width >= 2, r.height >= 2, let region = image.cropping(to: r) else { return nil }

        let block = blockSize(for: r)
        let cols = max(1, Int((r.width / block).rounded()))
        let rows = max(1, Int((r.height / block).rounded()))
        let space = CGColorSpace(name: CGColorSpace.sRGB)!

        guard let tiny = CGContext(data: nil, width: cols, height: rows, bitsPerComponent: 8, bytesPerRow: cols * 4,
                                   space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        tiny.setFillColor(CGColor(gray: 1, alpha: 1))
        tiny.fill(CGRect(x: 0, y: 0, width: cols, height: rows))
        tiny.interpolationQuality = .high // area-averaging downsample
        tiny.draw(region, in: CGRect(x: 0, y: 0, width: cols, height: rows))

        if let data = tiny.data {
            let pixels = data.bindMemory(to: UInt8.self, capacity: cols * rows * 4)
            for i in 0..<(cols * rows) {
                let shade = Int.random(in: -14...14) // same shift on all channels: looks like a natural mosaic
                for c in 0..<3 {
                    let v = Int(pixels[i * 4 + c]) + shade + Int.random(in: -6...6)
                    pixels[i * 4 + c] = UInt8(clamping: v)
                }
            }
        }
        guard let tinyImage = tiny.makeImage(),
              let out = CGContext(data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        out.interpolationQuality = .none // hard-edged squares
        out.draw(tinyImage, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        return out.makeImage()
    }
}
