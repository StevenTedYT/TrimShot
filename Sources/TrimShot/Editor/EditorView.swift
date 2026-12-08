import AppKit
import SwiftUI

/// Editor layout: the canvas runs edge to edge under the native (Liquid Glass) toolbar, tool options live
/// in a trailing inspector, and a small status bar at the bottom shows only zoom and file size.
struct EditorView: View {
    @ObservedObject var doc: EditorDocument
    let canvas: CanvasView

    static let inspectorWidth: CGFloat = 250
    /// Small enough for Split View and Stage Manager; toolbar items move to the overflow menu when narrow.
    static let minimumSize = CGSize(width: 720, height: 440)

    var body: some View {
        ZStack(alignment: .bottom) {
            CanvasRepresentable(canvas: canvas)
                .ignoresSafeArea()
            EditorStatusBar(doc: doc, canvas: canvas)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
        }
        .frame(minWidth: Self.minimumSize.width - Self.inspectorWidth, minHeight: Self.minimumSize.height)
        .toolbar { EditorToolbarContent(doc: doc) }
        .inspector(isPresented: $doc.showsInspector) {
            EditorInspector(doc: doc)
                .inspectorColumnWidth(min: 220, ideal: Self.inspectorWidth, max: 320)
        }
    }
}

struct CanvasRepresentable: NSViewRepresentable {
    let canvas: CanvasView
    func makeNSView(context: Context) -> CanvasView { canvas }
    func updateNSView(_ nsView: CanvasView, context: Context) { nsView.needsDisplay = true }
}

// MARK: - Toolbar

/// Three groups — tools · history · output — then the prominent action (Done, or Apply while cropping)
/// and the inspector toggle at the trailing edge.
struct EditorToolbarContent: ToolbarContent {
    @ObservedObject var doc: EditorDocument

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            ForEach([EditorTool.crop] + EditorTool.drawingTools) { toolToggle($0) }
        }

        ToolbarSpacer(.flexible)
        ToolbarItemGroup {
            Button { doc.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }
                .disabled(!doc.canUndo)
                .help("Undo (⌘Z)")
            Button { doc.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }
                .disabled(!doc.canRedo)
                .help("Redo (⇧⌘Z)")
        }

        ToolbarSpacer(.fixed)
        if doc.tool == .crop {
            ToolbarItem {
                Button("Cancel") { doc.cancelCrop() }
                    .help("Discard the crop (Esc)")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Button("Apply") { doc.applyCrop() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
                    .help("Apply the crop (Return)")
            }
        } else {
            ToolbarItemGroup {
                Button { doc.copyToClipboard() } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .help("Copy to clipboard (⌘C)")
                Button { doc.pinToScreen() } label: { Label("Pin to Screen", systemImage: "pin") }
                    .help("Pin to screen")
            }
            ToolbarSpacer(.fixed)
            ToolbarItem {
                Menu {
                    Button("Export…") { doc.saveAs(from: NSApp.keyWindow) }
                    Button("Save and Keep Editing") { doc.save() }
                } label: {
                    Text("Done")
                } primaryAction: {
                    doc.done()
                }
                .menuStyle(.button)
                .buttonStyle(.glassProminent)
                .tint(.accentColor)
                .fixedSize()
                .help("Save to \(AppSettings.shared.saveDirectory.lastPathComponent) and close (▾ for more options)")
            }
        }

        ToolbarSpacer(.fixed)
        ToolbarItem {
            Toggle(isOn: $doc.showsInspector) {
                Label("Inspector", systemImage: "sidebar.trailing")
            }
            .help("Show or hide the inspector (⌥⌘I)")
        }
    }

    private func toolToggle(_ tool: EditorTool) -> some View {
        Toggle(isOn: Binding(
            get: { doc.tool == tool },
            set: { if $0 { doc.selectTool(tool) } }
        )) {
            Label(tool.title, systemImage: tool.symbol)
        }
        .help("\(tool.title) (\(String(tool.shortcut).uppercased()))")
    }
}

// MARK: - Status bar

/// Information only (zoom level, file size): actions live in the toolbar, the inspector and the menu bar.
struct EditorStatusBar: View {
    @ObservedObject var doc: EditorDocument
    let canvas: CanvasView

    var body: some View {
        HStack(spacing: 8) {
            zoomMenu
            Spacer(minLength: 12)
            sizeInfo
        }
        .controlSize(.large)
    }

    private var zoomMenu: some View {
        Menu {
            Button("Zoom to Fit") { canvas.setZoom(nil) }
            Divider()
            ForEach([0.5, 1.0, 2.0, 4.0], id: \.self) { (value: Double) in
                Button("\(Int(value * 100))%") { canvas.setZoom(value) }
            }
        } label: {
            Text("\(doc.displayedZoomPercent)%").monospacedDigit()
        }
        .menuStyle(.button)
        .buttonStyle(.glass)
        .fixedSize()
        .help("Zoom (pinch or scroll to pan)")
        .accessibilityLabel("Zoom")
        .accessibilityValue("\(doc.displayedZoomPercent) percent")
    }

    private var sizeInfo: some View {
        HStack(spacing: 6) {
            if doc.isMeasuring && doc.originalBytes == nil {
                ProgressView().controlSize(.mini)
            }
            if let original = doc.originalBytes {
                Text(Self.format(original))
                    .strikethrough(doc.compressionSavings != nil, color: .secondary)
                    .foregroundStyle(doc.compressionSavings != nil ? .secondary : .primary)
            }
            if let compressed = doc.compressedBytes, let savings = doc.compressionSavings {
                Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                Text(Self.format(compressed))
                Text("−\(savings)%")
                    .font(.system(size: 11, weight: .bold))
                    // Not .green: system green on light glass is ~2.2:1, below the 4.5:1 text minimum.
                    .foregroundStyle(.primary)
            } else if doc.compressEnabled {
                ProgressView().controlSize(.mini)
            }
            Text("·").foregroundStyle(.tertiary)
            Text("\(Int(doc.visibleRect.width))×\(Int(doc.visibleRect.height))")
                .foregroundStyle(.secondary)
        }
        .font(.system(size: 12, weight: .medium).monospacedDigit())
        .lineLimit(1)
        .padding(.horizontal, 14)
        .frame(height: 32)
        .glassEffect(.regular, in: .capsule)
        .fixedSize()
        .help("File size of the exported image")
    }

    static func format(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}

// MARK: - Inspector

/// Options of the active tool (or of the selected annotation), the crop size, and export settings.
struct EditorInspector: View {
    @ObservedObject var doc: EditorDocument

    private static let lineWidths: [CGFloat] = [2, 4, 6, 10]
    private static let fontSizes: [CGFloat] = [12, 15, 18, 22, 28, 36, 48, 64, 80]

    var body: some View {
        Form {
            if let tool = doc.optionsTool {
                if tool == .crop {
                    cropSection
                } else {
                    if tool.usesColor {
                        Section("Color") { ColorSwatches(doc: doc) }
                    }
                    if tool.usesLineWidth || tool.usesFontSize || tool == .text {
                        Section("Style") {
                            if tool.usesLineWidth { lineWidthPicker }
                            if tool.usesFontSize { fontSizePicker }
                            if tool == .text { textStylePicker }
                        }
                    }
                }
            } else {
                Section {
                    Text(doc.tool == .select
                         ? "Select an annotation to change its style."
                         : "\(doc.tool.title) has no options.")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Toggle("Compress", isOn: $doc.compressEnabled)
            } header: {
                Text("Export")
            } footer: {
                Text("Exports an optimized palette PNG, lossless for most screenshots.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var cropSection: some View {
        let crop = (doc.pendingCrop ?? doc.fullRect).standardized.integral
        return Section {
            LabeledContent("Size") {
                Text("\(Int(crop.width)) × \(Int(crop.height))").monospacedDigit()
            }
            Button("Reset Crop") { doc.resetCrop() }
                .disabled(crop == doc.fullRect)
        } header: {
            Text("Crop")
        } footer: {
            Text("Drag the edges or corners. Return applies, Esc cancels.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var lineWidthPicker: some View {
        Picker("Line Width", selection: Binding(get: { doc.shownLineWidth }, set: { doc.setLineWidth($0) })) {
            ForEach(Self.lineWidths, id: \.self) { Text("\(Int($0)) pt").tag($0) }
        }
    }

    private var fontSizePicker: some View {
        let current = doc.shownFontSize
        let sizes = Set(Self.fontSizes + [current]).sorted()
        return Picker("Size", selection: Binding(get: { current }, set: { doc.setFontSize($0) })) {
            ForEach(sizes, id: \.self) { Text("\(Int($0)) pt").tag($0) }
        }
    }

    private var textStylePicker: some View {
        Picker("Text Style", selection: Binding(get: { doc.shownTextStyle }, set: { doc.setTextStyle($0) })) {
            ForEach(TextStyle.allCases) { Text($0.title).tag($0) }
        }
    }
}

/// Palette swatches plus the system colour panel, 24 pt targets.
struct ColorSwatches: View {
    @ObservedObject var doc: EditorDocument

    private let columns = Array(repeating: GridItem(.fixed(24), spacing: 8), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
            ForEach(Array(EditorDocument.palette.enumerated()), id: \.offset) { index, color in
                let isCurrent = Self.same(color, doc.shownColor)
                Button { doc.setColor(color) } label: {
                    Circle()
                        .fill(Color(nsColor: color))
                        .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 0.5))
                        .padding(3)
                        .overlay(Circle().strokeBorder(isCurrent ? Color.primary.opacity(0.85) : .clear, lineWidth: 2))
                        .frame(width: 24, height: 24)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(EditorDocument.paletteNames[index])
                .accessibilityLabel(EditorDocument.paletteNames[index])
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            Button { ColorPanelBridge.shared.open(for: doc) } label: {
                Circle()
                    .fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center))
                    .overlay(Circle().fill(.white).padding(6))
                    .padding(3)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Custom color…")
            .accessibilityLabel("Custom Color")
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Color")
    }

    private static func same(_ a: NSColor, _ b: NSColor) -> Bool {
        guard let a = a.usingColorSpace(.sRGB), let b = b.usingColorSpace(.sRGB) else { return false }
        return abs(a.redComponent - b.redComponent) < 0.01 && abs(a.greenComponent - b.greenComponent) < 0.01
            && abs(a.blueComponent - b.blueComponent) < 0.01
    }
}

// MARK: - Helpers

extension NSImage {
    /// A non-template colour dot for menus and toolbar labels.
    static func swatch(_ color: NSColor, size: CGFloat) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 0.5, dy: 0.5))
            color.setFill()
            path.fill()
            NSColor.black.withAlphaComponent(0.2).setStroke()
            path.lineWidth = 1
            path.stroke()
            return true
        }
        image.isTemplate = false
        return image
    }
}

/// Routes NSColorPanel changes to the editor document.
@MainActor
final class ColorPanelBridge: NSObject {
    static let shared = ColorPanelBridge()
    private weak var doc: EditorDocument?

    func open(for doc: EditorDocument) {
        self.doc = doc
        let panel = NSColorPanel.shared
        panel.showsAlpha = false
        panel.color = doc.shownColor
        panel.setTarget(self)
        panel.setAction(#selector(colorChanged(_:)))
        panel.orderFront(nil)
    }

    @objc private func colorChanged(_ sender: NSColorPanel) {
        doc?.setColor(sender.color)
    }
}
