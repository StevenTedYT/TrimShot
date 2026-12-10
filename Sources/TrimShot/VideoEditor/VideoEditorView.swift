import AppKit
import SwiftUI

struct VideoEditorView: View {
    @ObservedObject var doc: VideoEditorDocument
    @ObservedObject private var settings = AppSettings.shared
    @State private var showsInspector = true
    @FocusState private var timelineFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ExportOptionsBar()
            Divider()
            PlayerRepresentable(player: doc.player)
                .frame(minHeight: 240)
                .padding(16)
                .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            VideoTimeline(doc: doc)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .focusable()
        .focused($timelineFocused)
        .focusEffectDisabled()
        .defaultFocus($timelineFocused, true)
        .onKeyPress(.space) {
            doc.togglePlay()
            return .handled
        }
        .onKeyPress(.leftArrow) {
            doc.step(by: -1.0 / 60)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            doc.step(by: 1.0 / 60)
            return .handled
        }
        .sheet(isPresented: $doc.editingBlurArea) {
            BlurAreaSheet(doc: doc)
        }
        .sheet(isPresented: $doc.editingZoomCenter) {
            ZoomCenterSheet(doc: doc)
        }
        .toolbar {
            ToolbarItemGroup {
                Button {
                    doc.export(to: .clipboard)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                .help(Text("Copy the exported video (⌘C)"))
                Button {
                    doc.exportWithPanel()
                } label: {
                    Label("Export Video…", systemImage: "square.and.arrow.up")
                }
                .help(Text("Export the video to a location you choose (⇧⌘S)"))
            }
            // Two separate outcomes: a project people can reopen, and a video file to share.
            if !doc.isSavedProject {
                ToolbarItem {
                    Button("Save Project…") { doc.saveProject() }
                        .help(Text("Save a .trimshot file you can reopen to change your edits (⌘S)"))
                }
            }
            ToolbarItem {
                Button("Export") { doc.export(to: .folder) }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut("e", modifiers: .command)
                    .help(Text("Export the video to your recordings folder (⌘E)"))
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showsInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.trailing")
                }
                .help(Text("Show or hide the inspector"))
            }
        }
        .inspector(isPresented: $showsInspector) {
            VideoInspector(doc: doc)
                .inspectorColumnWidth(min: 240, ideal: 270, max: 340)
        }
        .sheet(isPresented: Binding(get: { doc.exportProgress != nil }, set: { _ in })) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Exporting \(settings.videoFormat.label)…").font(.headline)
                ProgressView(value: doc.exportProgress ?? 0)
                    .frame(width: 320)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { doc.cancelExport() }
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(20)
        }
    }
}

func formatTime(_ seconds: Double) -> String {
    let clamped = max(0, seconds)
    let minutes = Int(clamped) / 60
    let rest = clamped - Double(minutes * 60)
    return String(format: "%d:%04.1f", minutes, rest)
}

struct VideoTimeline: View {
    @ObservedObject var doc: VideoEditorDocument
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    doc.togglePlay()
                } label: {
                    Label(doc.isPlaying ? "Pause" : "Play", systemImage: doc.isPlaying ? "pause.fill" : "play.fill")
                        .labelStyle(.iconOnly)
                        .frame(width: 18, height: 18)
                }
                .buttonStyle(.glass)
                .controlSize(.large)
                .help(doc.isPlaying ? Text("Pause (Space)") : Text("Play (Space)"))

                Text("\(formatTime(doc.currentTime)) / \(formatTime(doc.duration))")
                    .font(.body.monospacedDigit())
                    .accessibilityLabel(Text("Time \(formatTime(doc.currentTime)) of \(formatTime(doc.duration))"))
                Spacer()
                Button {
                    doc.addZoom()
                } label: {
                    Label("Add Zoom", systemImage: "plus.magnifyingglass")
                }
                .help(Text("Add a zoom at the playhead"))
                Button {
                    doc.applySmartZooms()
                } label: {
                    Label("Smart Zoom", systemImage: "wand.and.sparkles")
                }
                .help(Text("Replace zooms with ones made from your clicks and typing"))
                Button {
                    doc.addBlur()
                } label: {
                    Label("Add Blur", systemImage: "eye.slash")
                }
                .help(Text("Blur an area to hide private content"))
                Text("Trimmed length \(formatTime(doc.trimEnd - doc.edits.trimStart))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            TrimTrack(doc: doc)
                .frame(height: 44)
            SegmentTrack(items: $doc.edits.zooms, selection: $doc.selectedZoom, duration: doc.duration,
                         color: .orange, name: Text("Zooms"), symbol: "plus.magnifyingglass",
                         title: { String(format: "%.1f×", $0.scale) },
                         description: { Text("Zoom \(String(format: "%.1f", $0.scale)) times, from \(formatTime($0.start)) to \(formatTime($0.end))") },
                         onAdd: { doc.seek(to: $0); doc.addZoom() },
                         onDelete: { doc.deleteSelectedZoom() }, rowHeight: 28)
            SegmentTrack(items: $doc.edits.blurs, selection: $doc.selectedBlur, duration: doc.duration,
                         color: .teal, name: Text("Blurred areas"), symbol: "eye.slash",
                         title: { $0.isTracked ? String(localized: "Tracked") : String(localized: "Blur") },
                         description: { Text("Blurred area from \(formatTime($0.start)) to \(formatTime($0.end))") },
                         onAdd: { doc.seek(to: $0); doc.addBlur() },
                         onDelete: { doc.deleteSelectedBlur() }, rowHeight: 24)
        }
    }
}

struct TrimTrack: View {
    @ObservedObject var doc: VideoEditorDocument
    private let handleWidth: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let x = { (time: Double) in CGFloat(time / max(doc.duration, 0.001)) * width }
            let time = { (position: CGFloat) in Double(min(max(position, 0), width) / width) * doc.duration }
            let start = x(doc.edits.trimStart)
            let end = x(doc.trimEnd)

            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.quaternary)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { doc.seek(to: time($0.location.x)) })
                    .accessibilityElement()
                    .accessibilityLabel(Text("Playhead"))
                    .accessibilityValue(Text(formatTime(doc.currentTime)))
                    .accessibilityAdjustableAction { direction in
                        doc.step(by: direction == .increment ? 1 : -1)
                    }

                RoundedRectangle(cornerRadius: 8)
                    .fill(Color.accentColor.opacity(0.18))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 2))
                    .frame(width: max(end - start, handleWidth * 2))
                    .offset(x: start)
                    .allowsHitTesting(false)

                handle(label: Text("Trim start"), value: doc.edits.trimStart)
                    .offset(x: start)
                    .gesture(DragGesture().onChanged { doc.setTrimStart(time($0.location.x)) })
                    .accessibilityAdjustableAction { direction in
                        doc.setTrimStart(doc.edits.trimStart + (direction == .increment ? 0.1 : -0.1))
                    }

                handle(label: Text("Trim end"), value: doc.trimEnd)
                    .offset(x: max(end - handleWidth, 0))
                    .gesture(DragGesture().onChanged { doc.setTrimEnd(time($0.location.x)) })
                    .accessibilityAdjustableAction { direction in
                        doc.setTrimEnd(doc.trimEnd + (direction == .increment ? 0.1 : -0.1))
                    }

                Rectangle()
                    .fill(Color.primary)
                    .frame(width: 2)
                    .offset(x: min(max(x(doc.currentTime) - 1, 0), width - 2))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .coordinateSpace(.named("track"))
        }
    }

    private func handle(label: Text, value: Double) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.accentColor)
            .frame(width: handleWidth)
            .overlay(Capsule().fill(.white.opacity(0.9)).frame(width: 2, height: 16))
            .contentShape(Rectangle().inset(by: -6))
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(Text(formatTime(value)))
    }
}

struct SegmentTrack<Item: TimelineSegment>: View {
    @Binding var items: [Item]
    @Binding var selection: UUID?
    let duration: Double
    let color: Color
    let name: Text
    let symbol: String
    let title: (Item) -> String
    let description: (Item) -> Text
    let onAdd: (Double) -> Void
    let onDelete: () -> Void
    var rowHeight: CGFloat = 26
    @State private var dragOrigin: (id: UUID, start: Double)?
    @State private var space = UUID()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let lanes = [Item].lanes(for: items)
        let laneCount = max(1, (lanes.values.max() ?? 0) + 1)
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let perSecond = width / CGFloat(max(duration, 0.001))
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quinary)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in onAdd(Double(location.x / perSecond)) }
                    .onTapGesture { selection = nil }
                    .accessibilityHidden(true)
                ForEach(items) { item in
                    segment(item, perSecond: perSecond)
                        .offset(y: CGFloat(lanes[item.id] ?? 0) * rowHeight)
                }
            }
            .coordinateSpace(.named(space))
        }
        .frame(height: CGFloat(laneCount) * rowHeight)
        .animation(reduceMotion ? nil : .snappy, value: laneCount)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func segment(_ item: Item, perSecond: CGFloat) -> some View {
        let selected = selection == item.id
        let width = max(CGFloat(item.length) * perSecond, 16)
        return ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(color.opacity(selected ? 0.9 : 0.6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.primary : .clear, lineWidth: 1.5))
            Label(title(item), systemImage: symbol)
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.black.opacity(0.85))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .opacity(width > 60 ? 1 : 0)
            HStack {
                edge { items.setStart(item.id, to: Double($0 / perSecond), duration: duration) }
                Spacer()
                edge { items.setEnd(item.id, to: Double($0 / perSecond), duration: duration) }
            }
        }
        .frame(width: width, height: rowHeight - 2)
        .offset(x: CGFloat(item.start) * perSecond)
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(space))
            .onChanged { value in
                if dragOrigin?.id != item.id { dragOrigin = (item.id, item.start) }
                let start = (dragOrigin?.start ?? item.start) + Double(value.translation.width / perSecond)
                items.move(item.id, to: start, duration: duration)
                selection = item.id
            }
            .onEnded { _ in dragOrigin = nil })
        .onTapGesture { selection = item.id }
        .accessibilityElement()
        .accessibilityLabel(description(item))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { selection = item.id }
        .accessibilityAction(named: Text("Delete")) {
            selection = item.id
            onDelete()
        }
    }

    private func edge(_ onDrag: @escaping (CGFloat) -> Void) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named(space)).onChanged { onDrag($0.location.x) })
    }
}

/// Format and compression used by Export, Copy and Export…, kept at the top left of the editor.
struct ExportOptionsBar: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        HStack(spacing: 16) {
            Picker("Export format", selection: $settings.videoFormat) {
                ForEach(VideoFormat.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
            Picker("Compression", selection: $settings.videoCompression) {
                ForEach(VideoCompression.allCases) { Text($0.label).tag($0) }
            }
            .fixedSize()
            .help(Text(settings.videoCompression.summary))
            Spacer(minLength: 0)
        }
        .pickerStyle(.menu)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

struct VideoInspector: View {
    @ObservedObject var doc: VideoEditorDocument
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        Form {
            if let id = doc.selectedZoom {
                Section("Selected Zoom") {
                    Slider(value: doc.zoomBinding(id, \.scale, fallback: 2), in: 1.2...4) {
                        Text("Amount")
                    }
                    Toggle("Follow cursor", isOn: Binding(
                        get: { doc.zoomBinding(id, \.center, fallback: nil).wrappedValue == nil },
                        set: { follow in doc.setSelectedZoomCenter(follow ? nil : CGPoint(x: 0.5, y: 0.5)) }))
                    Button("Edit Position…") { doc.editingZoomCenter = true }
                    Button("Delete Zoom", role: .destructive) { doc.deleteSelectedZoom() }
                }
            }

            if let id = doc.selectedBlur {
                Section("Selected Blur") {
                    Picker("Style", selection: doc.blurBinding(id, \.style, fallback: .blur)) {
                        Text("Blur").tag(BlurStyle.blur)
                        Text("Pixelate").tag(BlurStyle.pixelate)
                    }
                    .pickerStyle(.segmented)
                    Slider(value: doc.blurBinding(id, \.intensity, fallback: 0.6), in: 0.2...1) { Text("Intensity") }
                    Button("Edit Area…") { doc.editingBlurArea = true }
                    Toggle("Follow content", isOn: Binding(
                        get: { doc.blurBinding(id, \.track, fallback: []).wrappedValue.isEmpty == false || doc.trackingProgress != nil },
                        set: { doc.setTracking($0) }))
                        .disabled(doc.trackingProgress != nil)
                    if let progress = doc.trackingProgress {
                        ProgressView(value: progress) { Text("Tracking…") }
                    }
                    Button("Delete Blur", role: .destructive) { doc.deleteSelectedBlur() }
                }
            }

            Section("Background") {
                Toggle("Show background", isOn: $doc.edits.showsBackground)
                if !doc.edits.showsBackground {
                    Text(settings.videoFormat == .mp4
                         ? "The video fills the frame. MP4 has no transparency, so rounded corners turn black: choose MOV or GIF to keep them transparent."
                         : "The video fills the frame, and rounded corners stay transparent.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 10), count: 6), spacing: 10) {
                    ForEach(Array(BackgroundStyle.presets.enumerated()), id: \.offset) { index, style in
                        Button {
                            doc.edits.background = style
                        } label: {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(LinearGradient(colors: [Color(style.top), Color(style.bottom)],
                                                     startPoint: .top, endPoint: .bottom))
                                .frame(width: 32, height: 32)
                                .overlay(RoundedRectangle(cornerRadius: 8)
                                    .strokeBorder(doc.edits.background == style ? Color.accentColor : Color.primary.opacity(0.15),
                                                  lineWidth: doc.edits.background == style ? 2.5 : 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(BackgroundStyle.names[index]))
                        .accessibilityAddTraits(doc.edits.background == style ? .isSelected : [])
                    }
                }
                .disabled(!doc.edits.showsBackground)
                ColorPicker("Top color", selection: colorBinding(\.background.top), supportsOpacity: false)
                    .disabled(!doc.edits.showsBackground)
                ColorPicker("Bottom color", selection: colorBinding(\.background.bottom), supportsOpacity: false)
                    .disabled(!doc.edits.showsBackground)
            }

            Section("Frame") {
                Slider(value: $doc.edits.padding, in: 0...0.2) { Text("Padding") }
                    .disabled(!doc.edits.showsBackground)
                Slider(value: $doc.edits.cornerRadius, in: 0...0.06) { Text("Corners") }
                Slider(value: $doc.edits.shadow, in: 0...1) { Text("Shadow") }
                    .disabled(!doc.edits.showsBackground)
            }

            if doc.hasWebcam {
                Section("Camera") {
                    Toggle("Show camera", isOn: $doc.edits.showsWebcam)
                    Picker("Shape", selection: $doc.edits.webcamShape) {
                        Text("Bubble").tag(WebcamShape.circle)
                        Text("Rectangle").tag(WebcamShape.rectangle)
                    }
                    .disabled(!doc.edits.showsWebcam)
                    Picker("Position", selection: $doc.edits.webcamCorner) {
                        Text("Top left").tag(Corner.topLeading)
                        Text("Top right").tag(Corner.topTrailing)
                        Text("Bottom left").tag(Corner.bottomLeading)
                        Text("Bottom right").tag(Corner.bottomTrailing)
                    }
                    .disabled(!doc.edits.showsWebcam)
                    Slider(value: $doc.edits.webcamSize, in: 0.12...0.4) { Text("Size") }
                        .disabled(!doc.edits.showsWebcam)
                }
            }

            if doc.hasKeystrokes {
                Section("Keyboard") {
                    Toggle("Show keystrokes", isOn: $doc.edits.showsKeystrokes)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Keys")
                        Picker("Keys", selection: $doc.edits.keystrokeMode) {
                            Text("All").tag(KeystrokeMode.all)
                            Text("Shortcuts").tag(KeystrokeMode.shortcuts)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(!doc.edits.showsKeystrokes)
                    Picker("Position", selection: $doc.edits.keystrokePosition) {
                        Text("Bottom").tag(KeystrokePosition.bottom)
                        Text("Top").tag(KeystrokePosition.top)
                        Text("Bottom left").tag(KeystrokePosition.bottomLeading)
                        Text("Bottom right").tag(KeystrokePosition.bottomTrailing)
                    }
                    .disabled(!doc.edits.showsKeystrokes)
                    Slider(value: $doc.edits.keystrokeSize, in: 0.6...2) { Text("Size") }
                        .disabled(!doc.edits.showsKeystrokes)
                    Slider(value: $doc.edits.keystrokeOpacity, in: 0.2...1) { Text("Opacity") }
                        .disabled(!doc.edits.showsKeystrokes)
                }
            }

            Section("Cursor") {
                Toggle("Show cursor", isOn: $doc.edits.showsCursor)
                Slider(value: $doc.edits.cursorScale, in: 0.5...3) { Text("Size") }
                    .disabled(!doc.edits.showsCursor)
                Slider(value: $doc.edits.cursorSmoothing, in: 0...1) { Text("Smoothing") }
                    .disabled(!doc.edits.showsCursor)
                Slider(value: $doc.edits.cursorOpacity, in: 0.2...1) { Text("Opacity") }
                    .disabled(!doc.edits.showsCursor)
                Toggle("Highlight clicks", isOn: $doc.edits.showsClicks)
            }
        }
        .formStyle(.grouped)
    }

    private func colorBinding(_ keyPath: WritableKeyPath<RecordingEdits, RGBColor>) -> Binding<Color> {
        Binding {
            Color(doc.edits[keyPath: keyPath])
        } set: { color in
            guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return }
            doc.edits[keyPath: keyPath] = RGBColor(Double(srgb.redComponent), Double(srgb.greenComponent),
                                                   Double(srgb.blueComponent))
        }
    }
}

extension Color {
    init(_ rgb: RGBColor) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

struct BlurAreaSheet: View {
    @ObservedObject var doc: VideoEditorDocument
    @State private var frame: CGImage?
    @State private var rect = CGRect(x: 0.35, y: 0.35, width: 0.3, height: 0.3)
    @State private var dragStart: CGPoint?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Drag over the area to blur").font(.headline)
            GeometryReader { geo in
                let size = fittedSize(in: geo.size)
                ZStack(alignment: .topLeading) {
                    if let frame {
                        Image(decorative: frame, scale: 1).resizable().frame(width: size.width, height: size.height)
                    } else {
                        Rectangle().fill(.quaternary).frame(width: size.width, height: size.height)
                    }
                    Rectangle()
                        .fill(Color.teal.opacity(0.25))
                        .overlay(Rectangle().strokeBorder(Color.teal, lineWidth: 2))
                        .frame(width: rect.width * size.width, height: rect.height * size.height)
                        .offset(x: rect.minX * size.width, y: rect.minY * size.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                    let start = dragStart ?? value.startLocation
                    dragStart = start
                    let a = normalized(start, in: size), b = normalized(value.location, in: size)
                    rect = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
                }.onEnded { _ in dragStart = nil })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement()
                .accessibilityLabel(Text("Video frame"))
                .accessibilityValue(Text("Blurred area \(Int(rect.width * 100)) by \(Int(rect.height * 100)) percent"))
            }
            .frame(width: 720, height: 440)
            HStack {
                Text("Turn on Follow content to make the blur move with what's inside it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", role: .cancel) { doc.editingBlurArea = false }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    doc.setSelectedBlurRect(rect)
                    doc.editingBlurArea = false
                }
                .keyboardShortcut(.defaultAction)
                .disabled(rect.width < 0.01 || rect.height < 0.01)
            }
        }
        .padding(20)
        .task {
            if let index = doc.selectedBlurIndex, doc.edits.blurs.indices.contains(index) {
                rect = doc.edits.blurs[index].rect(at: doc.currentTime)
            }
            frame = await doc.rawFrame(at: doc.currentTime)
        }
    }

    private func fittedSize(in available: CGSize) -> CGSize {
        let source = doc.composer.sourceSize
        let scale = min(available.width / source.width, available.height / source.height)
        return CGSize(width: source.width * scale, height: source.height * scale)
    }

    private func normalized(_ point: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: min(max(point.x / size.width, 0), 1), y: min(max(point.y / size.height, 0), 1))
    }
}

struct ZoomCenterSheet: View {
    @ObservedObject var doc: VideoEditorDocument
    @State private var frame: CGImage?
    @State private var center = CGPoint(x: 0.5, y: 0.5)

    private var scale: Double {
        doc.selectedZoomIndex.map { doc.edits.zooms[$0].scale } ?? 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Click where the zoom should look").font(.headline)
            GeometryReader { geo in
                let size = fittedSize(in: geo.size)
                let viewport = CGSize(width: size.width / scale, height: size.height / scale)
                let clamped = ZoomTimeline.clampedCenter(center, scale: scale)
                ZStack(alignment: .topLeading) {
                    if let frame {
                        Image(decorative: frame, scale: 1).resizable().frame(width: size.width, height: size.height)
                    } else {
                        Rectangle().fill(.quaternary).frame(width: size.width, height: size.height)
                    }
                    Rectangle()
                        .fill(Color.orange.opacity(0.15))
                        .overlay(Rectangle().strokeBorder(Color.orange, lineWidth: 2))
                        .frame(width: viewport.width, height: viewport.height)
                        .offset(x: clamped.x * size.width - viewport.width / 2,
                                y: clamped.y * size.height - viewport.height / 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .frame(width: size.width, height: size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                    center = CGPoint(x: min(max(value.location.x / size.width, 0), 1),
                                     y: min(max(value.location.y / size.height, 0), 1))
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityElement()
                .accessibilityLabel(Text("Video frame"))
                .accessibilityValue(Text("Zoom centre at \(Int(clamped.x * 100)) percent across, \(Int(clamped.y * 100)) percent down"))
                .accessibilityAdjustableAction { direction in
                    center.x = min(max(center.x + (direction == .increment ? 0.05 : -0.05), 0), 1)
                }
            }
            .frame(width: 720, height: 440)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { doc.editingZoomCenter = false }
                    .keyboardShortcut(.cancelAction)
                Button("Done") {
                    doc.setSelectedZoomCenter(center)
                    doc.editingZoomCenter = false
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .task {
            if let index = doc.selectedZoomIndex {
                let zoom = doc.edits.zooms[index]
                center = zoom.center ?? CGPoint(x: 0.5, y: 0.5)
                frame = await doc.rawFrame(at: (zoom.start + zoom.end) / 2)
            }
        }
    }

    private func fittedSize(in available: CGSize) -> CGSize {
        let source = doc.composer.sourceSize
        let fit = min(available.width / source.width, available.height / source.height)
        return CGSize(width: source.width * fit, height: source.height * fit)
    }
}
