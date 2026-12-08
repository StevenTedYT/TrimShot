import AppKit

/// Draws annotations into a flipped (top-left origin) context, in image pixel coordinates.
/// Text drawing requires `NSGraphicsContext.current` to wrap the same CGContext.
enum AnnotationRenderer {
    static func draw(_ a: Annotation, in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let color = a.color.cgColor
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch a.kind {
        case .rectangle(let r):
            let rect = r.standardized
            let radius = min(a.lineWidth, rect.width / 2, rect.height / 2)
            let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            fillOrStroke(path, a, color, in: ctx)

        case .ellipse(let r):
            fillOrStroke(CGPath(ellipseIn: r.standardized, transform: nil), a, color, in: ctx)

        case .line(let p0, let p1):
            ctx.setStrokeColor(color)
            ctx.setLineWidth(a.lineWidth)
            ctx.strokeLineSegments(between: [p0, p1])

        case .arrow(let p0, let p1):
            guard let path = arrowPath(from: p0, to: p1, width: a.lineWidth) else { return }
            ctx.setFillColor(color)
            ctx.setStrokeColor(color)
            ctx.setLineWidth(max(1, a.lineWidth * 0.25))
            ctx.addPath(path)
            ctx.drawPath(using: .fillStroke)

        case .pen(let points):
            ctx.setStrokeColor(color)
            ctx.setFillColor(color)
            ctx.setLineWidth(a.lineWidth)
            guard let first = points.first else { return }
            if points.count == 1 {
                ctx.fillEllipse(in: CGRect(x: first.x - a.lineWidth / 2, y: first.y - a.lineWidth / 2,
                                           width: a.lineWidth, height: a.lineWidth))
                return
            }
            let path = CGMutablePath()
            path.move(to: first)
            for i in 1..<points.count {
                let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2, y: (points[i - 1].y + points[i].y) / 2)
                path.addQuadCurve(to: mid, control: points[i - 1])
            }
            path.addLine(to: points[points.count - 1])
            ctx.addPath(path)
            ctx.strokePath()

        case .highlight(let rects):
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(a.color.withAlphaComponent(0.85).cgColor)
            for r in rects where r.width > 0 && r.height > 0 {
                let radius = min(r.height * 0.15, 6)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
            }
            ctx.fillPath()

        case .text(let t):
            let size = textSize(t)
            let rect = CGRect(origin: t.origin, size: size)
            if t.style == .background {
                let pad = t.fontSize * 0.3
                let bg = rect.insetBy(dx: -pad, dy: -pad * 0.5)
                let radius = min(bg.height / 2, t.fontSize * 0.45)
                ctx.setFillColor(color)
                ctx.addPath(CGPath(roundedRect: bg, cornerWidth: radius, cornerHeight: radius, transform: nil))
                ctx.fillPath()
            }
            let string = NSAttributedString(string: t.string, attributes: textAttributes(for: t, color: a.color))
            string.draw(with: rect, options: [.usesLineFragmentOrigin])

        case .counter(let c, let n, let r):
            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor.black.withAlphaComponent(0.3).cgColor)
            ctx.setFillColor(color)
            ctx.fillEllipse(in: rect)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(r * 0.12)
            ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.06, dy: r * 0.06))
            let textColor: NSColor = a.color.isLight ? .black : .white
            let label = NSAttributedString(string: "\(n)", attributes: [
                .font: NSFont.systemFont(ofSize: r * (n > 9 ? 0.95 : 1.15), weight: .bold),
                .foregroundColor: textColor,
            ])
            let size = label.size()
            label.draw(at: CGPoint(x: c.x - size.width / 2, y: c.y - size.height / 2))

        case .redact, .spotlight:
            break // drawn by the document (they depend on the base image)
        }
    }

    private static func fillOrStroke(_ path: CGPath, _ a: Annotation, _ color: CGColor, in ctx: CGContext) {
        ctx.addPath(path)
        if a.filled {
            ctx.setFillColor(color)
            ctx.fillPath()
        } else {
            ctx.setStrokeColor(color)
            ctx.setLineWidth(a.lineWidth)
            ctx.strokePath()
        }
    }

    /// Tapered shaft + solid head.
    static func arrowPath(from p0: CGPoint, to p1: CGPoint, width lw: CGFloat) -> CGPath? {
        let dx = p1.x - p0.x, dy = p1.y - p0.y
        let length = hypot(dx, dy)
        guard length > 1 else { return nil }
        let ux = dx / length, uy = dy / length
        let nx = -uy, ny = ux
        let headLength = min(length * 0.6, max(lw * 4.2, 12))
        let headHalf = headLength * 0.48
        let base = CGPoint(x: p1.x - ux * headLength, y: p1.y - uy * headLength)
        let tail = lw * 0.2, neck = lw * 0.55

        func pt(_ p: CGPoint, _ k: CGFloat) -> CGPoint { CGPoint(x: p.x + nx * k, y: p.y + ny * k) }
        let path = CGMutablePath()
        path.move(to: pt(p0, tail))
        path.addLine(to: pt(base, neck))
        path.addLine(to: pt(base, headHalf))
        path.addLine(to: p1)
        path.addLine(to: pt(base, -headHalf))
        path.addLine(to: pt(base, -neck))
        path.addLine(to: pt(p0, -tail))
        path.closeSubpath()
        return path
    }

    static func textAttributes(for t: TextContent, color: NSColor) -> [NSAttributedString.Key: Any] {
        let font = NSFont.systemFont(ofSize: t.fontSize, weight: .bold)
        switch t.style {
        case .plain:
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(color.isLight ? 0.55 : 0.2)
            shadow.shadowBlurRadius = 2
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            return [.font: font, .foregroundColor: color, .shadow: shadow]
        case .outline:
            return [.font: font, .foregroundColor: color,
                    .strokeColor: color.isLight ? NSColor.black : NSColor.white,
                    .strokeWidth: -4.0]
        case .background:
            return [.font: font, .foregroundColor: color.isLight ? NSColor.black : NSColor.white]
        }
    }

    static func textSize(_ t: TextContent) -> CGSize {
        let string = NSAttributedString(string: t.string.isEmpty ? " " : t.string,
                                        attributes: [.font: NSFont.systemFont(ofSize: t.fontSize, weight: .bold)])
        let rect = string.boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin])
        return CGSize(width: ceil(rect.width) + 2, height: ceil(rect.height))
    }
}

extension NSColor {
    var isLight: Bool {
        guard let c = usingColorSpace(.sRGB) else { return false }
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent > 0.7
    }
}
