import AppKit
import UniformTypeIdentifiers

/// Editor model: base image, annotations, crop, tool state and undo history.
@MainActor
final class EditorDocument: ObservableObject {
    let image: CGImage
    let scale: CGFloat
    let imageSize: CGSize

    @Published var annotations: [Annotation] = [] { didSet { scheduleSizeUpdate() } }
    @Published var cropRect: CGRect? { didSet { scheduleSizeUpdate() } }
    @Published private(set) var tool: EditorTool = .arrow
    @Published private(set) var color: NSColor = EditorDocument.defaultColor(for: .arrow)
    @Published private(set) var lineWidth: CGFloat = 4      // points
    @Published private(set) var fontSize: CGFloat = 22      // points
    @Published private(set) var textStyle: TextStyle = .plain
    @Published var selectedID: UUID?
    @Published var draft: Annotation?
    @Published var pendingCrop: CGRect?
    @Published private(set) var textLines: [RecognizedTextLine] = []
    @Published private(set) var isRecognizingText = true
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false

    /// Edits since the last save or copy: closing the window then asks before discarding them.
    @Published private(set) var hasUnsavedChanges = false
    /// File this image was opened from or last saved to (window title and proxy icon).
    @Published private(set) var fileURL: URL?
    /// NSDocument-style change count: +1 per edit or redo, −1 per undo.
    private var changeCount = 0 { didSet { hasUnsavedChanges = changeCount != savedChangeCount } }
    private var savedChangeCount = 0 { didSet { hasUnsavedChanges = changeCount != savedChangeCount } }

    // Zoom: nil = fit to window; otherwise 1.0 = 100 % (native point size).
    @Published var zoomSetting: CGFloat?
    @Published var displayedZoomPercent = 100
    /// Trailing inspector with the tool options (View › Show/Hide Inspector).
    @Published var showsInspector = true

    // File size & compression
    @Published var compressEnabled = AppSettings.shared.compressScreenshots { didSet { scheduleSizeUpdate(immediately: true) } }
    @Published private(set) var originalBytes: Int?
    @Published private(set) var compressedBytes: Int?
    @Published private(set) var isMeasuring = false
    private var sizeTask: Task<Void, Never>?

    /// Set by the window controller: closes the editor (used by "Done").
    var closeHandler: (() -> Void)?

    private struct Snapshot {
        let annotations: [Annotation]
        let cropRect: CGRect?
        /// What the step did, for the Edit menu ("Undo Arrow"); nil keeps the plain title.
        var actionName: String?
    }

    private var undoStack: [Snapshot] = [] { didSet { canUndo = !undoStack.isEmpty } }
    private var redoStack: [Snapshot] = [] { didSet { canRedo = !redoStack.isEmpty } }
    private var toolColors: [EditorTool: NSColor] = [:]
    private var lastStyleUndo: (id: UUID, date: Date)?
    private var redactCache: [String: CGImage] = [:]

    static let palette: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // red
        NSColor(srgbRed: 1.00, green: 0.58, blue: 0.00, alpha: 1), // orange
        NSColor(srgbRed: 1.00, green: 0.84, blue: 0.04, alpha: 1), // yellow
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // green
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), // blue
        NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1), // purple
        NSColor(srgbRed: 0.10, green: 0.10, blue: 0.10, alpha: 1), // black
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // white
    ]

    static let paletteNames = ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Black", "White"]

    static func defaultColor(for tool: EditorTool) -> NSColor {
        tool == .highlight ? palette[2] : palette[0]
    }

    init(capture: CapturedImage, fileURL: URL? = nil) {
        self.fileURL = fileURL
        image = capture.cgImage
        scale = capture.scale
        imageSize = CGSize(width: capture.cgImage.width, height: capture.cgImage.height)

        let image = self.image
        Task {
            let lines = await Task.detached(priority: .userInitiated) { TextRecognizer.recognizeLines(in: image) }.value
            self.textLines = lines
            self.isRecognizingText = false
        }
        scheduleSizeUpdate(immediately: true)
    }

    var fullRect: CGRect { CGRect(origin: .zero, size: imageSize) }
    var visibleRect: CGRect { cropRect ?? fullRect }

    var selected: Annotation? { annotations.first { $0.id == selectedID } }

    /// Tool whose sub-options the inspector shows: the active tool, or the selected annotation's tool.
    var optionsTool: EditorTool? {
        let t = (tool == .select || selected != nil && tool != .crop) ? (selected?.tool ?? tool) : tool
        return t.hasOptions ? t : nil
    }

    // Values shown in the options bar (the selection's own style when there is one).
    var shownColor: NSColor { selected.map(\.color) ?? color }
    var shownLineWidth: CGFloat {
        guard let a = selected, a.tool?.usesLineWidth == true else { return lineWidth }
        return (a.lineWidth / scale).rounded()
    }
    var shownFontSize: CGFloat {
        switch selected?.kind {
        case .text(let t)?: return (t.fontSize / scale).rounded()
        case .counter(_, _, let r)?: return (r / scale / 0.7).rounded()
        default: return fontSize
        }
    }
    var shownTextStyle: TextStyle {
        if case .text(let t)? = selected?.kind { return t.style }
        return textStyle
    }

    // MARK: - Undo

    var undoActionName: String? { undoStack.last?.actionName }
    var redoActionName: String? { redoStack.last?.actionName }

    func registerUndo(_ actionName: String? = nil) {
        // Edited after undoing past the saved state: that state can no longer be reached.
        if changeCount < savedChangeCount { savedChangeCount = .min }
        changeCount += 1
        undoStack.append(Snapshot(annotations: annotations, cropRect: cropRect, actionName: actionName))
        if undoStack.count > 200 { undoStack.removeFirst() }
        redoStack.removeAll()
        lastStyleUndo = nil
    }

    func undo() {
        guard let snapshot = undoStack.popLast() else { return }
        changeCount -= 1
        redoStack.append(Snapshot(annotations: annotations, cropRect: cropRect, actionName: snapshot.actionName))
        apply(snapshot)
    }

    func redo() {
        guard let snapshot = redoStack.popLast() else { return }
        changeCount += 1
        undoStack.append(Snapshot(annotations: annotations, cropRect: cropRect, actionName: snapshot.actionName))
        apply(snapshot)
    }

    /// Drops the last undo step (used when a just-created empty text is discarded).
    func discardLastUndo() {
        guard undoStack.popLast() != nil else { return }
        changeCount -= 1
    }

    /// The current content has been saved or copied.
    private func markExported() { savedChangeCount = changeCount }

    private func apply(_ snapshot: Snapshot) {
        annotations = snapshot.annotations
        cropRect = snapshot.cropRect
        if let id = selectedID, !annotations.contains(where: { $0.id == id }) { selectedID = nil }
        if pendingCrop != nil { pendingCrop = cropRect ?? fullRect }
        lastStyleUndo = nil
    }

    // MARK: - Tool & style

    func selectTool(_ newTool: EditorTool) {
        if tool == .crop, newTool != .crop { commitPendingCrop() }
        draft = nil
        tool = newTool
        color = toolColors[newTool] ?? Self.defaultColor(for: newTool)
        if newTool == .crop {
            pendingCrop = cropRect ?? fullRect
            selectedID = nil
        } else {
            pendingCrop = nil
        }
    }

    func setColor(_ newColor: NSColor) {
        color = newColor
        toolColors[tool] = newColor
        updateSelected { $0.color = newColor }
    }

    func setLineWidth(_ width: CGFloat) {
        lineWidth = width
        updateSelected { a in
            switch a.kind {
            case .rectangle, .ellipse, .line, .arrow, .pen: a.lineWidth = width * scale
            default: break
            }
        }
    }

    func setFontSize(_ size: CGFloat) {
        fontSize = size
        updateSelected { a in
            switch a.kind {
            case .text(var t):
                t.fontSize = size * scale
                a.kind = .text(t)
            case .counter(let c, let n, _):
                a.kind = .counter(center: c, number: n, radius: counterRadius(for: size))
            default: break
            }
        }
    }

    func setTextStyle(_ style: TextStyle) {
        textStyle = style
        updateSelected { a in
            if case .text(var t) = a.kind {
                t.style = style
                a.kind = .text(t)
            }
        }
    }

    /// Applies a style change to the selection, coalescing rapid changes into one undo step.
    private func updateSelected(_ change: (inout Annotation) -> Void) {
        guard let id = selectedID, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        if let last = lastStyleUndo, last.id == id, Date().timeIntervalSince(last.date) < 1.5 {
            // same burst of edits
        } else {
            registerUndo(String(localized: "Style Change"))
        }
        lastStyleUndo = (id, Date())
        change(&annotations[index])
    }

    private func counterRadius(for fontSize: CGFloat) -> CGFloat { max(10, fontSize * 0.7) * scale }

    // MARK: - Editing

    func hitTest(_ p: CGPoint, tolerance: CGFloat) -> Annotation? {
        annotations.last { $0.hitTest(p, tolerance: tolerance) }
    }

    func updateAnnotation(_ id: UUID, _ change: (inout Annotation) -> Void) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        change(&annotations[index])
    }

    func moveAnnotation(_ id: UUID, by delta: CGPoint) {
        guard let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        annotations[index].offset(by: delta)
    }

    func deleteSelection() {
        guard let id = selectedID else { return }
        registerUndo(String(localized: "Delete"))
        annotations.removeAll { $0.id == id }
        selectedID = nil
    }

    func addCounter(at p: CGPoint) {
        let next = (annotations.compactMap { a -> Int? in
            if case .counter(_, let n, _) = a.kind { return n }
            return nil
        }.max() ?? 0) + 1
        registerUndo(EditorTool.counter.title)
        let a = Annotation(kind: .counter(center: p, number: next, radius: counterRadius(for: fontSize)),
                           color: color, lineWidth: 0)
        annotations.append(a)
        selectedID = a.id
    }

    func addText(at p: CGPoint) -> Annotation {
        let a = Annotation(kind: .text(TextContent(origin: p, string: "", fontSize: fontSize * scale, style: textStyle)),
                           color: color, lineWidth: 0)
        registerUndo(EditorTool.text.title)
        annotations.append(a)
        selectedID = a.id
        return a
    }

    func setText(_ id: UUID, string: String, isNew: Bool) {
        guard let index = annotations.firstIndex(where: { $0.id == id }), case .text(var t) = annotations[index].kind else { return }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            if isNew {
                annotations.remove(at: index)
                discardLastUndo()
            } else {
                registerUndo(String(localized: "Delete"))
                annotations.remove(at: index)
            }
            selectedID = nil
            return
        }
        guard t.string != string else { return }
        if !isNew { registerUndo(String(localized: "Typing")) }
        t.string = string
        annotations[index].kind = .text(t)
    }

    /// Builds the in-progress annotation for a drag from `a` to `b`.
    func makeDraft(from a: CGPoint, to b: CGPoint, constrain: Bool) -> Annotation? {
        let lw = lineWidth * scale
        let id = draft?.id ?? UUID()
        var end = b
        func rect() -> CGRect {
            var r = CGRect(corner: a, end)
            if constrain {
                let side = max(r.width, r.height)
                r = CGRect(x: end.x < a.x ? a.x - side : a.x, y: end.y < a.y ? a.y - side : a.y, width: side, height: side)
            }
            return r
        }
        if constrain && (tool == .line || tool == .arrow) {
            let angle = atan2(b.y - a.y, b.x - a.x)
            let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
            let length = a.distance(to: b)
            end = CGPoint(x: a.x + cos(snapped) * length, y: a.y + sin(snapped) * length)
        }

        let kind: Annotation.Kind
        switch tool {
        case .rectangle, .filledRectangle: kind = .rectangle(rect())
        case .ellipse: kind = .ellipse(rect())
        case .redact: kind = .redact(rect())
        case .spotlight: kind = .spotlight(rect())
        case .line: kind = .line(a, end)
        case .arrow: kind = .arrow(a, end)
        case .pen: kind = .pen([a])
        case .highlight: kind = .highlight(highlightRects(from: a, to: b))
        default: return nil
        }
        return Annotation(id: id, kind: kind, color: color, lineWidth: lw, filled: tool == .filledRectangle)
    }

    func appendPenPoint(_ p: CGPoint) {
        guard var d = draft, case .pen(var points) = d.kind else { return }
        if let last = points.last, last.distance(to: p) < 1.5 { return }
        points.append(p)
        d.kind = .pen(points)
        draft = d
    }

    func commitDraft() {
        guard let d = draft else { return }
        draft = nil
        let minSize: CGFloat = 3
        switch d.kind {
        case .rectangle(let r), .ellipse(let r), .redact(let r), .spotlight(let r):
            guard r.width >= minSize, r.height >= minSize else { return }
        case .line(let a, let b), .arrow(let a, let b):
            guard a.distance(to: b) >= minSize else { return }
        case .highlight(let rects):
            guard rects.contains(where: { $0.width >= minSize }) else { return }
        default: break
        }
        registerUndo(tool.title)
        annotations.append(d)
        selectedID = d.id
    }

    // MARK: - Crop

    /// Applies the crop frame being edited (no-op when not cropping).
    func commitPendingCrop() {
        guard let pending = pendingCrop?.standardized.integral.intersection(fullRect) else { return }
        pendingCrop = nil
        guard pending.width >= 4, pending.height >= 4 else { return }
        let newCrop: CGRect? = pending == fullRect ? nil : pending
        if newCrop != cropRect {
            registerUndo(String(localized: "Crop"))
            cropRect = newCrop
        }
    }

    func applyCrop() {
        commitPendingCrop()
        selectTool(.select)
    }

    /// Before exporting: an open crop frame counts as applied.
    func finishCropIfNeeded() {
        if tool == .crop { applyCrop() }
    }

    func cancelCrop() {
        pendingCrop = nil
        selectTool(.select)
    }

    func resetCrop() { pendingCrop = fullRect }

    // MARK: - OCR-aligned highlighting

    /// Snaps a highlighter drag to the recognised text lines: the result is made of perfectly straight
    /// bars covering whole words, like selecting text. Off text, it falls back to a straight bar.
    func highlightRects(from p0: CGPoint, to p1: CGPoint) -> [CGRect] {
        let pad = 2 * scale
        guard let i0 = lineIndex(at: p0) else {
            let h = max(fontSize, 16) * scale
            return [CGRect(x: min(p0.x, p1.x), y: p0.y - h / 2, width: abs(p1.x - p0.x), height: h)]
        }
        let i1 = lineIndex(near: p1, column: textLines[i0].rect) ?? i0

        func segment(_ line: RecognizedTextLine, from x0: CGFloat, to x1: CGFloat) -> CGRect {
            let lo = min(x0, x1), hi = max(x0, x1)
            let words = line.words.filter { $0.maxX >= lo && $0.minX <= hi }
            let start = words.map(\.minX).min() ?? max(lo, line.rect.minX)
            let end = words.map(\.maxX).max() ?? min(hi, line.rect.maxX)
            return CGRect(x: start - pad, y: line.rect.minY - pad,
                          width: max(0, end - start) + pad * 2, height: line.rect.height + pad * 2)
        }

        if i0 == i1 { return [segment(textLines[i0], from: p0.x, to: p1.x)] }

        let (top, topPoint, bottom, bottomPoint) = textLines[i0].rect.midY < textLines[i1].rect.midY
            ? (textLines[i0], p0, textLines[i1], p1)
            : (textLines[i1], p1, textLines[i0], p0)
        let column = top.rect.union(bottom.rect)
        let middle = textLines.filter {
            $0.rect.midY > top.rect.midY && $0.rect.midY < bottom.rect.midY
                && $0.rect.maxX > column.minX && $0.rect.minX < column.maxX
        }
        var rects = [segment(top, from: topPoint.x, to: top.rect.maxX)]
        rects += middle.map { segment($0, from: $0.rect.minX, to: $0.rect.maxX) }
        rects.append(segment(bottom, from: bottom.rect.minX, to: bottomPoint.x))
        return rects
    }

    private func lineIndex(at p: CGPoint) -> Int? {
        let hits = textLines.indices.filter {
            let r = textLines[$0].rect
            return r.insetBy(dx: -6 * scale, dy: -r.height * 0.3).contains(p)
        }
        return hits.min { abs(textLines[$0].rect.midY - p.y) < abs(textLines[$1].rect.midY - p.y) }
    }

    private func lineIndex(near p: CGPoint, column: CGRect) -> Int? {
        if let exact = lineIndex(at: p) { return exact }
        let candidates = textLines.indices.filter {
            let r = textLines[$0].rect
            return r.maxX > min(column.minX, p.x) && r.minX < max(column.maxX, p.x)
        }
        guard let best = candidates.min(by: { abs(textLines[$0].rect.midY - p.y) < abs(textLines[$1].rect.midY - p.y) })
        else { return nil }
        let r = textLines[best].rect
        return abs(r.midY - p.y) < r.height * 1.2 ? best : nil
    }

    // MARK: - Rendering

    private func redactedImage(for rect: CGRect) -> CGImage? {
        let r = Redactor.pixelRect(for: rect, imageSize: imageSize)
        let key = "\(r.minX),\(r.minY),\(r.width),\(r.height)"
        if let cached = redactCache[key] { return cached }
        guard let output = Redactor.redact(image, rect: r) else { return nil }
        if redactCache.count > 64 { redactCache.removeAll() }
        redactCache[key] = output
        return output
    }

    /// Draws the image and all annotations into a flipped context using image pixel coordinates.
    /// - Parameter pointSize: size of one screen point in image pixels (for selection outlines).
    func render(in ctx: CGContext, pointSize: CGFloat, showSelection: Bool, hiddenID: UUID? = nil) {
        ctx.drawFlipped(image, in: fullRect)

        var all = annotations
        if let draft { all.append(draft) }
        if let hiddenID { all.removeAll { $0.id == hiddenID } }

        for a in all {
            if case .redact(let r) = a.kind, let redacted = redactedImage(for: r) {
                ctx.drawFlipped(redacted, in: Redactor.pixelRect(for: r, imageSize: imageSize))
            }
        }

        let spots: [CGRect] = all.compactMap {
            if case .spotlight(let r) = $0.kind { return r.standardized }
            return nil
        }
        if !spots.isEmpty {
            let path = CGMutablePath()
            path.addRect(fullRect)
            for r in spots {
                let radius = min(8 * scale, r.width / 2, r.height / 2)
                path.addRoundedRect(in: r, cornerWidth: radius, cornerHeight: radius)
            }
            ctx.saveGState()
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
        }

        for a in all {
            switch a.kind {
            case .redact, .spotlight: continue
            default: AnnotationRenderer.draw(a, in: ctx)
            }
        }

        if showSelection, let selected, selected.id != hiddenID {
            let accent = NSColor.controlAccentColor.cgColor
            ctx.saveGState()
            ctx.setStrokeColor(accent)
            ctx.setLineWidth(1.5 * pointSize)
            let handles = selected.handles
            if selected.isRectBased {
                ctx.stroke(selected.bounds)
            } else if handles.isEmpty {
                ctx.setLineDash(phase: 0, lengths: [5 * pointSize, 3 * pointSize])
                ctx.stroke(selected.bounds.insetBy(dx: -4 * pointSize, dy: -4 * pointSize))
            }
            let radius = 5 * pointSize
            for h in handles {
                let r = CGRect(x: h.x - radius, y: h.y - radius, width: radius * 2, height: radius * 2)
                ctx.setFillColor(accent)
                ctx.fillEllipse(in: r)
                ctx.setStrokeColor(NSColor.white.cgColor)
                ctx.setLineWidth(1.5 * pointSize)
                ctx.strokeEllipse(in: r)
            }
            ctx.restoreGState()
        }
    }

    /// The final image: crop applied, annotations burned in (redactions included, irreversibly).
    func renderFlattened() -> CGImage? {
        let r = visibleRect.integral
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: Int(r.width), height: Int(r.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: r.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        ctx.interpolationQuality = .high

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        render(in: ctx, pointSize: 1, showSelection: false)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    // MARK: - Size & compression

    func scheduleSizeUpdate(immediately: Bool = false) {
        sizeTask?.cancel()
        sizeTask = Task { [weak self] in
            if !immediately { try? await Task.sleep(nanoseconds: 450_000_000) }
            guard let self, !Task.isCancelled, let flat = self.renderFlattened() else { return }
            let scale = self.scale, format = AppSettings.shared.imageFormat, compress = self.compressEnabled
            self.isMeasuring = true
            let sizes = await Task.detached(priority: .utility) { () -> (Int?, Int?) in
                let original = ImageExporter.encode(flat, scale: scale, format: format)?.count
                let compressed = compress ? ImageCompressor.palettePNG(flat, scale: scale)?.data.count : nil
                return (original, compressed)
            }.value
            guard !Task.isCancelled else { return }
            self.originalBytes = sizes.0
            self.compressedBytes = sizes.1
            self.isMeasuring = false
        }
    }

    /// Percentage saved by compression (0…100), when known.
    var compressionSavings: Int? {
        guard compressEnabled, let o = originalBytes, let c = compressedBytes, o > 0 else { return nil }
        return max(0, Int((Double(o - min(o, c)) / Double(o) * 100).rounded()))
    }

    /// Encoded file for export: palette PNG when compression is on (if it's actually smaller).
    func exportData() -> (data: Data, format: ImageFormat)? {
        guard let flat = renderFlattened() else { return nil }
        let format = AppSettings.shared.imageFormat
        let regular = ImageExporter.encode(flat, scale: scale, format: format)
        if compressEnabled, let compressed = ImageCompressor.palettePNG(flat, scale: scale)?.data,
           compressed.count < (regular?.count ?? .max) {
            return (compressed, .png)
        }
        return regular.map { ($0, format) }
    }

    // MARK: - Image actions

    func pinToScreen() {
        finishCropIfNeeded()
        guard let image = renderFlattened() else { return }
        PinnedImageWindow.show(CapturedImage(cgImage: image, scale: scale))
    }

    /// Copies a QR code's payload, or all the recognised text (same as Capture Text).
    func copyRecognizedText() {
        finishCropIfNeeded()
        guard let image = renderFlattened() else { return }
        Task { await SmartCopy.perform(on: image) }
    }

    // MARK: - Export

    func copyToClipboard() {
        finishCropIfNeeded()
        guard let flat = renderFlattened() else { return }
        if compressEnabled, let export = exportData() {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setData(export.data, forType: .png)
        } else {
            ImageExporter.copy(flat, scale: scale)
        }
        markExported()
        HUD.show(String(localized: "Copied to clipboard"))
    }

    @discardableResult
    func save() -> Bool {
        finishCropIfNeeded()
        guard let export = exportData() else { return false }
        do {
            let url = try ImageExporter.save(data: export.data, format: export.format)
            ImageExporter.revealIfWanted(url)
            markExported()
            fileURL = url
            HUD.show(String(localized: "Saved to \(url.deletingLastPathComponent().lastPathComponent)"), detail: url.lastPathComponent,
                     symbol: "square.and.arrow.down.fill")
            return true
        } catch {
            ErrorAlert.saveFailed(error)
            return false
        }
    }

    /// "Done": save into the configured folder (Downloads by default) and close the editor.
    func done() {
        if save() { closeHandler?() }
    }

    func saveAs(from window: NSWindow?) {
        finishCropIfNeeded()
        guard let export = exportData() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [export.format.utType]
        panel.nameFieldStringValue = ImageExporter.defaultFilename(format: export.format)
        panel.directoryURL = AppSettings.shared.saveDirectory
        let handler: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try export.data.write(to: url, options: .atomic)
                self.markExported()
                self.fileURL = url
                HUD.show(String(localized: "Saved"), detail: url.lastPathComponent, symbol: "square.and.arrow.down.fill")
            } catch {
                ErrorAlert.saveFailed(error)
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: handler) } else { handler(panel.runModal()) }
    }
}
