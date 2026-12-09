import AppKit

enum EditorTool: String, CaseIterable, Identifiable {
    case crop
    case select, rectangle, filledRectangle, ellipse, line, arrow, text, redact, spotlight, counter, pen, highlight

    var id: String { rawValue }

    /// Drawing tools shown in the main toolbar group (crop has its own button).
    static let drawingTools: [EditorTool] = [
        .select, .rectangle, .filledRectangle, .ellipse, .line, .arrow,
        .text, .redact, .spotlight, .counter, .pen, .highlight,
    ]

    var title: String {
        switch self {
        case .select: return String(localized: "Select")
        case .crop: return String(localized: "Crop")
        case .rectangle: return String(localized: "Rectangle")
        case .filledRectangle: return String(localized: "Filled Rectangle")
        case .ellipse: return String(localized: "Ellipse")
        case .line: return String(localized: "Line")
        case .arrow: return String(localized: "Arrow")
        case .text: return String(localized: "Text")
        case .redact: return String(localized: "Pixelate")
        case .spotlight: return String(localized: "Spotlight")
        case .counter: return String(localized: "Step Counter")
        case .pen: return String(localized: "Pen")
        case .highlight: return String(localized: "Highlight Text")
        }
    }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .crop: return "crop"
        case .rectangle: return "square"
        case .filledRectangle: return "square.fill"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.down.left"
        case .text: return "textformat"
        case .redact: return "checkerboard.rectangle"
        case .spotlight: return "rectangle.inset.filled"
        case .counter: return "1.circle.fill"
        case .pen: return "pencil"
        case .highlight: return "highlighter"
        }
    }

    var shortcut: Character {
        switch self {
        case .select: return "v"
        case .crop: return "c"
        case .rectangle: return "r"
        case .filledRectangle: return "f"
        case .ellipse: return "o"
        case .line: return "l"
        case .arrow: return "a"
        case .text: return "t"
        case .redact: return "b"
        case .spotlight: return "s"
        case .counter: return "n"
        case .pen: return "p"
        case .highlight: return "h"
        }
    }

    var usesLineWidth: Bool { [.arrow, .rectangle, .ellipse, .line, .pen].contains(self) }
    var usesFontSize: Bool { [.text, .counter].contains(self) }
    var usesColor: Bool { ![.select, .crop, .redact, .spotlight].contains(self) }
    /// Tools that get a contextual options bar at the bottom of the editor.
    var hasOptions: Bool { self == .crop || usesColor || usesLineWidth || usesFontSize }
}

enum TextStyle: String, CaseIterable, Identifiable {
    case plain, outline, background

    var id: String { rawValue }
    var title: String {
        switch self {
        case .plain: return String(localized: "Plain")
        case .outline: return String(localized: "Outline")
        case .background: return String(localized: "Background")
        }
    }
}

struct TextContent {
    var origin: CGPoint
    var string: String
    var fontSize: CGFloat
    var style: TextStyle = .plain
}

/// One annotation, stored in image pixel coordinates (top-left origin).
struct Annotation: Identifiable {
    enum Kind {
        case rectangle(CGRect)
        case ellipse(CGRect)
        case line(CGPoint, CGPoint)
        case arrow(CGPoint, CGPoint)
        case pen([CGPoint])
        case highlight([CGRect])
        case text(TextContent)
        case redact(CGRect)
        case spotlight(CGRect)
        case counter(center: CGPoint, number: Int, radius: CGFloat)
    }

    var id = UUID()
    var kind: Kind
    var color: NSColor
    var lineWidth: CGFloat
    var filled = false

    /// The tool that creates this kind of annotation.
    var tool: EditorTool? {
        switch kind {
        case .rectangle: return filled ? .filledRectangle : .rectangle
        case .ellipse: return .ellipse
        case .line: return .line
        case .arrow: return .arrow
        case .pen: return .pen
        case .highlight: return .highlight
        case .text: return .text
        case .redact: return .redact
        case .spotlight: return .spotlight
        case .counter: return .counter
        }
    }

    var isText: Bool {
        if case .text = kind { return true }
        return false
    }

    var bounds: CGRect {
        switch kind {
        case .rectangle(let r), .ellipse(let r), .redact(let r), .spotlight(let r):
            return r.standardized
        case .line(let a, let b), .arrow(let a, let b):
            return CGRect(corner: a, b).insetBy(dx: -lineWidth * 2, dy: -lineWidth * 2)
        case .pen(let points):
            guard let first = points.first else { return .zero }
            var r = CGRect(origin: first, size: .zero)
            for p in points { r = r.union(CGRect(origin: p, size: .zero)) }
            return r.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        case .highlight(let rects):
            return rects.reduce(CGRect.null) { $0.union($1) }
        case .text(let t):
            return CGRect(origin: t.origin, size: AnnotationRenderer.textSize(t))
        case .counter(let c, _, let r):
            return CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        }
    }

    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Bool {
        switch kind {
        case .line(let a, let b), .arrow(let a, let b):
            return p.distance(toSegment: a, b) <= lineWidth / 2 + tolerance
        case .pen(let points):
            if points.count == 1 { return p.distance(to: points[0]) <= lineWidth + tolerance }
            for i in 1..<points.count where p.distance(toSegment: points[i - 1], points[i]) <= lineWidth / 2 + tolerance {
                return true
            }
            return false
        case .highlight(let rects):
            return rects.contains { $0.insetBy(dx: -tolerance, dy: -tolerance).contains(p) }
        default:
            return bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(p)
        }
    }

    /// Resize handles: rect corners (tl, tr, bl, br) or line/arrow endpoints.
    var handles: [CGPoint] {
        switch kind {
        case .rectangle(let r), .ellipse(let r), .redact(let r), .spotlight(let r):
            let s = r.standardized
            return [CGPoint(x: s.minX, y: s.minY), CGPoint(x: s.maxX, y: s.minY),
                    CGPoint(x: s.minX, y: s.maxY), CGPoint(x: s.maxX, y: s.maxY)]
        case .line(let a, let b), .arrow(let a, let b):
            return [a, b]
        default:
            return []
        }
    }

    var isRectBased: Bool {
        switch kind {
        case .rectangle, .ellipse, .redact, .spotlight: return true
        default: return false
        }
    }

    mutating func setRect(_ r: CGRect) {
        switch kind {
        case .rectangle: kind = .rectangle(r)
        case .ellipse: kind = .ellipse(r)
        case .redact: kind = .redact(r)
        case .spotlight: kind = .spotlight(r)
        default: break
        }
    }

    mutating func setEndpoint(_ index: Int, to p: CGPoint) {
        switch kind {
        case .line(let a, let b): kind = index == 0 ? .line(p, b) : .line(a, p)
        case .arrow(let a, let b): kind = index == 0 ? .arrow(p, b) : .arrow(a, p)
        default: break
        }
    }

    mutating func offset(by d: CGPoint) {
        func move(_ r: CGRect) -> CGRect { r.offsetBy(dx: d.x, dy: d.y) }
        switch kind {
        case .rectangle(let r): kind = .rectangle(move(r))
        case .ellipse(let r): kind = .ellipse(move(r))
        case .redact(let r): kind = .redact(move(r))
        case .spotlight(let r): kind = .spotlight(move(r))
        case .line(let a, let b): kind = .line(a + d, b + d)
        case .arrow(let a, let b): kind = .arrow(a + d, b + d)
        case .pen(let pts): kind = .pen(pts.map { $0 + d })
        case .highlight(let rects): kind = .highlight(rects.map(move))
        case .text(var t):
            t.origin = t.origin + d
            kind = .text(t)
        case .counter(let c, let n, let r): kind = .counter(center: c + d, number: n, radius: r)
        }
    }
}
