import AppKit
import Combine

/// The drawing surface: shows the image fitted in the view and turns mouse input into annotations.
final class CanvasView: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    let doc: EditorDocument
    private var observer: AnyCancellable?

    private var dragStart: CGPoint?
    private var lastDragPoint: CGPoint?
    private var movingID: UUID?
    private var didRegisterMoveUndo = false

    /// Which sides of the crop frame a drag moves (all four = move the whole frame).
    private struct CropEdges: OptionSet {
        let rawValue: Int
        static let left = CropEdges(rawValue: 1), right = CropEdges(rawValue: 2)
        static let top = CropEdges(rawValue: 4), bottom = CropEdges(rawValue: 8)
    }
    private enum CropDrag {
        case move(CGRect, CGPoint)
        case resize(CGRect, CropEdges)
    }
    private var cropDrag: CropDrag?

    private enum ResizeDrag {
        case rect(UUID, anchor: CGPoint)
        case endpoint(UUID, Int)
    }
    private var resizeDrag: ResizeDrag?

    /// Pan offset (view points) when the image is larger than the visible area.
    private var pan = CGPoint.zero

    private var textField: NSTextField?
    private var editingTextID: UUID?
    private var editingIsNew = false

    init(doc: EditorDocument) {
        self.doc = doc
        super.init(frame: .zero)
        observer = doc.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.needsDisplay = true
                self.window?.invalidateCursorRects(for: self)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Showing or hiding the inspector changes the safe area, not the frame: re-fit the image.
    override func layout() {
        super.layout()
        needsDisplay = true
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Geometry

    /// Image region currently displayed (the whole image while cropping).
    private var shownRect: CGRect { doc.tool == .crop ? doc.fullRect : doc.visibleRect }

    /// Space for the floating bottom bar.
    private let bottomInset: CGFloat = 60

    /// Visible area not covered by the (transparent, glass) toolbar or the inspector.
    private var layoutBounds: CGRect {
        // The canvas runs under the toolbar and the floating inspector; the safe area excludes both.
        var r = safeAreaRect.intersection(bounds)
        if r.isNull || r.isEmpty { r = bounds }
        r.size.height = max(40, r.height - bottomInset)
        return r
    }

    /// Zoom that fits the image in the window (never above 100 %).
    private var fitZoom: CGFloat {
        let available = layoutBounds.insetBy(dx: 32, dy: 24)
        let r = shownRect
        guard r.width > 0, r.height > 0 else { return 1 }
        return max(0.01, min(available.width / r.width, available.height / r.height, 1 / doc.scale))
    }

    /// View points per image pixel.
    private var zoom: CGFloat {
        if let setting = doc.zoomSetting { return setting / doc.scale }
        return fitZoom
    }

    private var imageFrame: CGRect {
        let z = zoom, r = shownRect
        let size = CGSize(width: r.width * z, height: r.height * z)
        let area = layoutBounds.insetBy(dx: 16, dy: 12)
        func axis(_ length: CGFloat, _ min: CGFloat, _ max: CGFloat, _ offset: CGFloat) -> CGFloat {
            let centered = (min + max) / 2 - length / 2
            guard length > max - min else { return centered }
            // Larger than the area: pan, but keep the image covering it.
            return Swift.min(min, Swift.max(max - length, centered + offset))
        }
        return CGRect(x: axis(size.width, area.minX, area.maxX, pan.x),
                      y: axis(size.height, area.minY, area.maxY, pan.y),
                      width: size.width, height: size.height).integral
    }

    func setZoom(_ setting: CGFloat?) {
        pan = .zero
        doc.zoomSetting = setting.map { min(8, max(0.1, $0)) }
    }

    private func publishZoom() {
        let percent = Int((zoom * doc.scale * 100).rounded())
        if percent != doc.displayedZoomPercent {
            DispatchQueue.main.async { [weak self] in self?.doc.displayedZoomPercent = percent }
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let frame = imageFrame, area = layoutBounds
        guard frame.width > area.width || frame.height > area.height else { return super.scrollWheel(with: event) }
        pan.x += event.scrollingDeltaX
        pan.y += event.scrollingDeltaY
        // Re-clamp the stored pan to what's reachable.
        let clamped = imageFrame
        let centeredX = area.midX - frame.width / 2, centeredY = area.midY - frame.height / 2
        pan = CGPoint(x: clamped.minX - centeredX, y: clamped.minY - centeredY)
        needsDisplay = true
    }

    override func magnify(with event: NSEvent) {
        let current = zoom * doc.scale
        setZoom(current * (1 + event.magnification))
    }

    private func toImage(_ p: CGPoint) -> CGPoint {
        let f = imageFrame, z = zoom, r = shownRect
        return CGPoint(x: (p.x - f.minX) / z + r.minX, y: (p.y - f.minY) / z + r.minY)
    }

    private func toView(_ p: CGPoint) -> CGPoint {
        let f = imageFrame, z = zoom, r = shownRect
        return CGPoint(x: (p.x - r.minX) * z + f.minX, y: (p.y - r.minY) * z + f.minY)
    }

    private func imagePoint(_ event: NSEvent) -> CGPoint {
        toImage(convert(event.locationInWindow, from: nil))
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        NSColor.underPageBackgroundColor.setFill()
        bounds.fill()
        guard doc.imageSize.width > 0 else { return }

        let frame = imageFrame, z = zoom, r = shownRect
        publishZoom()

        // Soft shadow + slightly rounded corners (display only; the export keeps square corners).
        let corner = min(3, frame.width / 8, frame.height / 8)
        let rounded = CGPath(roundedRect: frame, cornerWidth: corner, cornerHeight: corner, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 24, color: NSColor.black.withAlphaComponent(0.28).cgColor)
        ctx.addPath(rounded)
        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(rounded)
        ctx.clip()
        ctx.translateBy(x: frame.minX, y: frame.minY)
        ctx.scaleBy(x: z, y: z)
        ctx.translateBy(x: -r.minX, y: -r.minY)
        ctx.interpolationQuality = .high
        doc.render(in: ctx, pointSize: 1 / z, showSelection: doc.tool != .crop, hiddenID: editingTextID)
        if doc.tool == .crop, let crop = doc.pendingCrop { drawCropOverlay(crop.standardized, in: ctx, z: z) }
        ctx.restoreGState()
    }

    private func drawCropOverlay(_ crop: CGRect, in ctx: CGContext, z: CGFloat) {
        let path = CGMutablePath()
        path.addRect(doc.fullRect)
        path.addRect(crop)
        ctx.addPath(path)
        ctx.setFillColor(NSColor.black.withAlphaComponent(0.55).cgColor)
        ctx.fillPath(using: .evenOdd)

        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.45).cgColor)
        ctx.setLineWidth(1 / z)
        for i in 1...2 {
            let x = crop.minX + crop.width * CGFloat(i) / 3
            let y = crop.minY + crop.height * CGFloat(i) / 3
            ctx.strokeLineSegments(between: [CGPoint(x: x, y: crop.minY), CGPoint(x: x, y: crop.maxY),
                                             CGPoint(x: crop.minX, y: y), CGPoint(x: crop.maxX, y: y)])
        }
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(2 / z)
        ctx.stroke(crop)

        // Classic crop handles: L-shaped corners and short bars on each edge, drawn inside the frame.
        let thick = 5 / z
        let arm = min(26 / z, crop.width / 3, crop.height / 3)
        let bar = min(28 / z, crop.width / 4, crop.height / 4)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setShadow(offset: .zero, blur: 3 / z, color: NSColor.black.withAlphaComponent(0.5).cgColor)
        var handles: [CGRect] = []
        for (x, y, dx, dy) in [(crop.minX, crop.minY, 1.0, 1.0), (crop.maxX, crop.minY, -1.0, 1.0),
                               (crop.minX, crop.maxY, 1.0, -1.0), (crop.maxX, crop.maxY, -1.0, -1.0)] {
            handles.append(CGRect(corner: CGPoint(x: x, y: y), CGPoint(x: x + arm * dx, y: y + thick * dy)))
            handles.append(CGRect(corner: CGPoint(x: x, y: y), CGPoint(x: x + thick * dx, y: y + arm * dy)))
        }
        handles.append(CGRect(x: crop.midX - bar / 2, y: crop.minY, width: bar, height: thick))
        handles.append(CGRect(x: crop.midX - bar / 2, y: crop.maxY - thick, width: bar, height: thick))
        handles.append(CGRect(x: crop.minX, y: crop.midY - bar / 2, width: thick, height: bar))
        handles.append(CGRect(x: crop.maxX - thick, y: crop.midY - bar / 2, width: thick, height: bar))
        ctx.fill(handles)
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
    }

    private func corners(of r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
         CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) {
        if textField != nil { endTextEditing() }
        window?.makeFirstResponder(self)
        let p = imagePoint(event)
        dragStart = p
        lastDragPoint = p
        movingID = nil
        resizeDrag = nil
        didRegisterMoveUndo = false
        let tolerance = 6 / zoom

        // Grab a resize handle of the selected annotation (any tool but crop/text).
        if doc.tool != .crop, doc.tool != .text, let selected = doc.selected,
           let index = selected.handles.firstIndex(where: { $0.distance(to: p) <= 9 / zoom }) {
            if selected.isRectBased {
                let opposite = selected.handles[3 - index]
                resizeDrag = .rect(selected.id, anchor: opposite)
            } else {
                resizeDrag = .endpoint(selected.id, index)
            }
            return
        }

        switch doc.tool {
        case .select:
            if let hit = doc.hitTest(p, tolerance: tolerance) {
                doc.selectedID = hit.id
                if event.clickCount == 2, hit.isText {
                    beginEditingText(id: hit.id, isNew: false)
                    return
                }
                movingID = hit.id
            } else {
                doc.selectedID = nil
            }

        case .crop:
            let crop = (doc.pendingCrop ?? doc.fullRect).standardized
            let edges = cropEdges(at: p, of: crop)
            if !edges.isEmpty {
                cropDrag = .resize(crop, edges)
            } else if crop.contains(p) {
                cropDrag = .move(crop, p)
                NSCursor.closedHand.set()
            } else {
                cropDrag = nil  // classic crop: clicking outside the frame does nothing
            }

        case .text:
            if let hit = doc.hitTest(p, tolerance: tolerance), hit.isText {
                doc.selectedID = hit.id
                beginEditingText(id: hit.id, isNew: false)
            } else {
                let a = doc.addText(at: p)
                beginEditingText(id: a.id, isNew: true)
            }

        case .counter:
            if let selected = doc.selected, selected.hitTest(p, tolerance: tolerance) {
                movingID = selected.id
            } else {
                doc.addCounter(at: p)
            }

        default:
            // Grabbing the selected annotation moves it instead of drawing a new one.
            if let selected = doc.selected, selected.hitTest(p, tolerance: tolerance) {
                movingID = selected.id
                return
            }
            doc.selectedID = nil
            doc.draft = doc.makeDraft(from: p, to: p, constrain: false)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = imagePoint(event)
        defer { lastDragPoint = p }

        if let resize = resizeDrag {
            if !didRegisterMoveUndo {
                doc.registerUndo(String(localized: "Resize"))
                didRegisterMoveUndo = true
            }
            switch resize {
            case .rect(let id, let anchor):
                doc.updateAnnotation(id) { $0.setRect(CGRect(corner: anchor, p)) }
            case .endpoint(let id, let index):
                doc.updateAnnotation(id) { $0.setEndpoint(index, to: p) }
            }
            return
        }

        if let id = movingID, let last = lastDragPoint {
            if !didRegisterMoveUndo {
                doc.registerUndo(String(localized: "Move"))
                didRegisterMoveUndo = true
            }
            doc.moveAnnotation(id, by: p - last)
            return
        }

        switch doc.tool {
        case .select, .text, .counter:
            break
        case .crop:
            let full = doc.fullRect
            switch cropDrag {
            case .move(let original, let start):
                var r = original.offsetBy(dx: p.x - start.x, dy: p.y - start.y)
                r.origin.x = min(max(full.minX, r.origin.x), full.maxX - r.width)
                r.origin.y = min(max(full.minY, r.origin.y), full.maxY - r.height)
                doc.pendingCrop = r
            case .resize(let original, let edges):
                let q = clamp(p, to: full), minSide: CGFloat = 8
                var minX = original.minX, maxX = original.maxX, minY = original.minY, maxY = original.maxY
                if edges.contains(.left) { minX = min(q.x, maxX - minSide) }
                if edges.contains(.right) { maxX = max(q.x, minX + minSide) }
                if edges.contains(.top) { minY = min(q.y, maxY - minSide) }
                if edges.contains(.bottom) { maxY = max(q.y, minY + minSide) }
                doc.pendingCrop = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            case nil:
                break
            }
        case .pen:
            doc.appendPenPoint(p)
        default:
            guard let start = dragStart else { return }
            doc.draft = doc.makeDraft(from: start, to: p, constrain: event.modifierFlags.contains(.shift))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if resizeDrag != nil {
            resizeDrag = nil
            return
        }
        if movingID != nil {
            movingID = nil
            return
        }
        switch doc.tool {
        case .crop:
            cropDrag = nil
            window?.invalidateCursorRects(for: self)
        case .select, .text, .counter:
            break
        default:
            doc.commitDraft()
        }
        dragStart = nil
    }

    private func clamp(_ p: CGPoint, to r: CGRect) -> CGPoint {
        CGPoint(x: min(max(r.minX, p.x), r.maxX), y: min(max(r.minY, p.y), r.maxY))
    }

    /// Crop-frame sides under `p` (corners return two sides). Grab zone extends a little inside and outside.
    private func cropEdges(at p: CGPoint, of crop: CGRect) -> CropEdges {
        let t = 12 / zoom
        guard crop.insetBy(dx: -t, dy: -t).contains(p) else { return [] }
        var edges: CropEdges = []
        if abs(p.x - crop.minX) <= t { edges.insert(.left) } else if abs(p.x - crop.maxX) <= t { edges.insert(.right) }
        if abs(p.y - crop.minY) <= t { edges.insert(.top) } else if abs(p.y - crop.maxY) <= t { edges.insert(.bottom) }
        return edges
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        CGRect(corner: toView(CGPoint(x: r.minX, y: r.minY)), toView(CGPoint(x: r.maxX, y: r.maxY)))
    }

    private func addCropCursorRects() {
        let crop = viewRect((doc.pendingCrop ?? doc.fullRect).standardized)
        let t: CGFloat = 12
        addCursorRect(crop.insetBy(dx: t, dy: t), cursor: .openHand)
        let h = CGRect(x: crop.minX + t, y: 0, width: max(0, crop.width - 2 * t), height: 2 * t)
        let v = CGRect(x: 0, y: crop.minY + t, width: 2 * t, height: max(0, crop.height - 2 * t))
        addCursorRect(h.offsetBy(dx: 0, dy: crop.minY - t), cursor: .resizeUpDown)
        addCursorRect(h.offsetBy(dx: 0, dy: crop.maxY - t), cursor: .resizeUpDown)
        addCursorRect(v.offsetBy(dx: crop.minX - t, dy: 0), cursor: .resizeLeftRight)
        addCursorRect(v.offsetBy(dx: crop.maxX - t, dy: 0), cursor: .resizeLeftRight)
        for c in corners(of: crop) {
            addCursorRect(CGRect(x: c.x - t, y: c.y - t, width: 2 * t, height: 2 * t), cursor: .crosshair)
        }
    }

    override func resetCursorRects() {
        if doc.tool == .crop {
            addCropCursorRects()
            return
        }
        let cursor: NSCursor
        switch doc.tool {
        case .select: cursor = .arrow
        case .text: cursor = .iBeam
        default: cursor = .crosshair
        }
        addCursorRect(imageFrame, cursor: cursor)
    }

    // MARK: - Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 51, 117: // delete
            doc.deleteSelection()
            return
        case 53: // esc
            if doc.tool == .crop { doc.cancelCrop() } else { doc.selectedID = nil; doc.draft = nil }
            return
        case 36, 76: // return
            if doc.tool == .crop { doc.applyCrop() }
            return
        case 123, 124, 125, 126: // arrows: nudge selection
            guard let id = doc.selectedID else { break }
            let step = (flags.contains(.shift) ? 10 : 1) * doc.scale
            let delta: CGPoint
            switch event.keyCode {
            case 123: delta = CGPoint(x: -step, y: 0)
            case 124: delta = CGPoint(x: step, y: 0)
            case 125: delta = CGPoint(x: 0, y: step)
            default: delta = CGPoint(x: 0, y: -step)
            }
            doc.registerUndo(String(localized: "Move"))
            doc.moveAnnotation(id, by: delta)
            return
        default:
            break
        }

        if flags.subtracting(.shift).isEmpty,
           let c = event.charactersIgnoringModifiers?.lowercased().first,
           let tool = EditorTool.allCases.first(where: { $0.shortcut == c }) {
            doc.selectTool(tool)
            window?.invalidateCursorRects(for: self)
            return
        }
        super.keyDown(with: event)
    }

    // MARK: - Responder actions (menu bar)

    @objc func undo(_ sender: Any?) { doc.undo() }
    @objc func redo(_ sender: Any?) { doc.redo() }
    @objc func copy(_ sender: Any?) { doc.copyToClipboard() }
    @objc func delete(_ sender: Any?) { doc.deleteSelection() }
    @objc func saveDocument(_ sender: Any?) { doc.save() }
    @objc func saveDocumentAs(_ sender: Any?) { doc.saveAs(from: window) }

    // View menu
    private static let zoomSteps: [CGFloat] = [0.1, 0.25, 0.5, 0.75, 1, 1.5, 2, 3, 4, 6, 8]
    private var currentZoom: CGFloat { zoom * doc.scale }

    @objc func zoomIn(_ sender: Any?) {
        setZoom(Self.zoomSteps.first { $0 > currentZoom + 0.001 } ?? 8)
    }

    @objc func zoomOut(_ sender: Any?) {
        setZoom(Self.zoomSteps.last { $0 < currentZoom - 0.001 } ?? 0.1)
    }

    @objc func zoomToActualSize(_ sender: Any?) { setZoom(1) }
    @objc func zoomToFit(_ sender: Any?) { setZoom(nil) }
    @objc func toggleInspector(_ sender: Any?) { doc.showsInspector.toggle() }

    // Image menu
    @objc func copyRecognizedText(_ sender: Any?) { doc.copyRecognizedText() }
    @objc func pinToScreen(_ sender: Any?) { doc.pinToScreen() }
    @objc func toggleCompression(_ sender: Any?) { doc.compressEnabled.toggle() }

    // Tools menu
    @objc func selectToolFromMenu(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let tool = EditorTool(rawValue: raw) else { return }
        doc.selectTool(tool)
        window?.invalidateCursorRects(for: self)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)):
            menuItem.title = doc.undoActionName.map { String(localized: "Undo \($0)") } ?? String(localized: "Undo")
            return doc.canUndo
        case #selector(redo(_:)):
            menuItem.title = doc.redoActionName.map { String(localized: "Redo \($0)") } ?? String(localized: "Redo")
            return doc.canRedo
        case #selector(saveDocument(_:)):
            menuItem.title = String(localized: "Save") // the video editor renames it "Save Project…"
            return true
        case #selector(saveDocumentAs(_:)):
            menuItem.title = String(localized: "Export…")
            return true
        case #selector(delete(_:)): return doc.selectedID != nil
        case #selector(zoomIn(_:)): return currentZoom < 8 - 0.001
        case #selector(zoomOut(_:)): return currentZoom > 0.1 + 0.001
        case #selector(toggleInspector(_:)):
            menuItem.title = doc.showsInspector ? String(localized: "Hide Inspector") : String(localized: "Show Inspector")
            return true
        case #selector(toggleCompression(_:)):
            menuItem.state = doc.compressEnabled ? .on : .off
            return true
        case #selector(selectToolFromMenu(_:)):
            menuItem.state = menuItem.representedObject as? String == doc.tool.rawValue ? .on : .off
            return textField == nil // not while typing an annotation
        default: return true
        }
    }

    // MARK: - Text editing

    private func beginEditingText(id: UUID, isNew: Bool) {
        guard let annotation = doc.annotations.first(where: { $0.id == id }), case .text(let t) = annotation.kind else { return }
        let z = zoom
        let field = NSTextField(string: t.string)
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: t.fontSize * z, weight: .bold)
        field.textColor = annotation.color
        field.placeholderString = "Type…"
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self

        let origin = toView(t.origin)
        let size = AnnotationRenderer.textSize(t)
        field.frame = CGRect(x: origin.x - 2, y: origin.y, width: max(160, size.width * z + 40),
                             height: ceil(t.fontSize * z * 1.35))
        addSubview(field)
        textField = field
        editingTextID = id
        editingIsNew = isNew
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = textField else { return }
        let width = (field.attributedStringValue.size().width) + 40
        field.frame.size.width = max(160, width)
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        endTextEditing()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endTextEditing()
            return true
        }
        return false
    }

    private func endTextEditing() {
        guard let field = textField, let id = editingTextID else { return }
        textField = nil
        editingTextID = nil
        let string = field.stringValue
        field.delegate = nil
        field.removeFromSuperview()
        doc.setText(id, string: string, isNew: editingIsNew)
        window?.makeFirstResponder(self)
        needsDisplay = true
    }
}
