import AppKit

/// A captured image together with its pixel density (2 on Retina).
struct CapturedImage {
    let cgImage: CGImage
    let scale: CGFloat
    let date = Date()

    var pointSize: CGSize {
        CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
    }

    var nsImage: NSImage { NSImage(cgImage: cgImage, size: pointSize) }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Top-left of this screen in Core Graphics global coordinates (origin top-left of the main display).
    var cgOrigin: CGPoint {
        CGPoint(x: frame.minX, y: ScreenGeometry.primaryHeight - frame.maxY)
    }

    static var underMouse: NSScreen {
        let mouse = NSEvent.mouseLocation
        return screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? main ?? screens[0]
    }
}

enum ScreenGeometry {
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }

    /// Converts between Cocoa global coordinates (bottom-left origin) and CG global (top-left origin).
    /// The conversion is its own inverse.
    static func flip(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func flip(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// Converts a rect in screen-local, top-left points into Cocoa global coordinates.
    static func cocoaRect(_ local: CGRect, in screen: NSScreen) -> CGRect {
        CGRect(x: screen.frame.minX + local.minX,
               y: screen.frame.maxY - local.maxY,
               width: local.width, height: local.height)
    }
}

extension CGRect {
    init(corner a: CGPoint, _ b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    var center: CGPoint { CGPoint(x: midX, y: midY) }
}

extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }

    func distance(to p: CGPoint) -> CGFloat { hypot(x - p.x, y - p.y) }

    func distance(toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let len2 = dx * dx + dy * dy
        guard len2 > 0 else { return distance(to: a) }
        let t = max(0, min(1, ((x - a.x) * dx + (y - a.y) * dy) / len2))
        return distance(to: CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }
}

extension CGContext {
    /// Draws a CGImage right side up in a flipped (top-left origin) context.
    func drawFlipped(_ image: CGImage, in rect: CGRect) {
        saveGState()
        translateBy(x: 0, y: rect.minY + rect.maxY)
        scaleBy(x: 1, y: -1)
        draw(image, in: rect)
        restoreGState()
    }
}

extension CGImage {
    /// A downscaled copy whose longest side is at most `maxSide` pixels.
    func thumbnail(maxSide: Int) -> CGImage {
        let longest = max(width, height)
        guard longest > maxSide else { return self }
        let ratio = CGFloat(maxSide) / CGFloat(longest)
        let w = max(1, Int(CGFloat(width) * ratio)), h = max(1, Int(CGFloat(height) * ratio))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return self }
        ctx.interpolationQuality = .high
        ctx.draw(self, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage() ?? self
    }
}
