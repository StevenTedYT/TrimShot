import AppKit
import SwiftUI

struct VideoEditorView: View {
    @ObservedObject var doc: VideoEditorDocument
    @ObservedObject private var settings = AppSettings.shared
    @State private var showsInspector = true
    @FocusState private var timelineFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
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
        .onKeyPress(.delete) {
            guard doc.selectedZoom != nil else { return .ignored }
            doc.deleteSelectedZoom()
            return .handled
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
                    Label("Export…", systemImage: "square.and.arrow.up")
                }
                .help(Text("Export to a location you choose (⇧⌘S)"))
            }
            ToolbarItem {
                Button("Save") { doc.export(to: .folder) }
                    .buttonStyle(.glassProminent)
                    .help(Text("Export to your recordings folder (⌘S)"))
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
                Text("Trimmed length \(formatTime(doc.trimEnd - doc.edits.trimStart))")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Picker("Export format", selection: $settings.videoFormat) {
                    ForEach(VideoFormat.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.menu)
                .fixedSize()
            }
            TrimTrack(doc: doc)
                .frame(height: 44)
            ZoomTrack(doc: doc)
                .frame(height: 28)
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

struct ZoomTrack: View {
    @ObservedObject var doc: VideoEditorDocument
    @State private var dragOrigin: (id: ZoomSegment.ID, start: Double)?

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, 1)
            let perSecond = width / CGFloat(max(doc.duration, 0.001))
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.quinary)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { location in
                        doc.seek(to: Double(location.x / perSecond))
                        doc.addZoom()
                    }
                    .onTapGesture { doc.selectedZoom = nil }
                    .accessibilityHidden(true)
                ForEach(doc.edits.zooms) { zoom in
                    segment(zoom, perSecond: perSecond)
                }
            }
            .coordinateSpace(.named("zooms"))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Zooms"))
    }

    private func segment(_ zoom: ZoomSegment, perSecond: CGFloat) -> some View {
        let selected = doc.selectedZoom == zoom.id
        let width = max(CGFloat(zoom.length) * perSecond, 16)
        return ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.orange.opacity(selected ? 0.9 : 0.6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? Color.primary : .clear, lineWidth: 1.5))
            Label(String(format: "%.1f×", zoom.scale), systemImage: "plus.magnifyingglass")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.black.opacity(0.85))
                .labelStyle(.titleAndIcon)
                .lineLimit(1)
                .opacity(width > 60 ? 1 : 0)
            HStack {
                edge { doc.edits.zooms.setStart(zoom.id, to: Double($0) / Double(perSecond), duration: doc.duration) }
                Spacer()
                edge { doc.edits.zooms.setEnd(zoom.id, to: Double($0) / Double(perSecond), duration: doc.duration) }
            }
        }
        .frame(width: width)
        .offset(x: CGFloat(zoom.start) * perSecond)
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("zooms"))
            .onChanged { value in
                if dragOrigin?.id != zoom.id { dragOrigin = (zoom.id, zoom.start) }
                let start = (dragOrigin?.start ?? zoom.start) + Double(value.translation.width / perSecond)
                doc.edits.zooms.move(zoom.id, to: start, duration: doc.duration)
                doc.selectedZoom = zoom.id
            }
            .onEnded { _ in dragOrigin = nil })
        .onTapGesture { doc.selectedZoom = zoom.id }
        .accessibilityElement()
        .accessibilityLabel(Text("Zoom \(String(format: "%.1f", zoom.scale)) times, from \(formatTime(zoom.start)) to \(formatTime(zoom.end))"))
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { doc.selectedZoom = zoom.id }
        .accessibilityAction(named: Text("Delete")) {
            doc.selectedZoom = zoom.id
            doc.deleteSelectedZoom()
        }
    }

    private func edge(_ onDrag: @escaping (CGFloat) -> Void) -> some View {
        Rectangle()
            .fill(Color.clear)
            .frame(width: 8)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("zooms")).onChanged { onDrag($0.location.x) })
    }
}

struct VideoInspector: View {
    @ObservedObject var doc: VideoEditorDocument

    var body: some View {
        Form {
            if let index = doc.selectedZoomIndex {
                Section("Selected Zoom") {
                    Slider(value: $doc.edits.zooms[index].scale, in: 1.2...4) {
                        Text("Amount")
                    }
                    Toggle("Follow cursor", isOn: Binding(
                        get: { doc.edits.zooms[index].center == nil },
                        set: { follow in
                            doc.edits.zooms[index].center = follow ? nil : CGPoint(x: 0.5, y: 0.5)
                        }))
                    Button("Delete Zoom", role: .destructive) { doc.deleteSelectedZoom() }
                }
            }

            Section("Background") {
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
                ColorPicker("Top color", selection: colorBinding(\.background.top), supportsOpacity: false)
                ColorPicker("Bottom color", selection: colorBinding(\.background.bottom), supportsOpacity: false)
            }

            Section("Frame") {
                Slider(value: $doc.edits.padding, in: 0...0.2) { Text("Padding") }
                Slider(value: $doc.edits.cornerRadius, in: 0...0.06) { Text("Corners") }
                Slider(value: $doc.edits.shadow, in: 0...1) { Text("Shadow") }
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
