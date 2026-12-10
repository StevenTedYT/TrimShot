import CoreGraphics
import Foundation

struct RGBColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double

    init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: UInt32) {
        self.init(Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
}

struct BackgroundStyle: Codable, Equatable, Hashable {
    var top: RGBColor
    var bottom: RGBColor

    static let presets: [BackgroundStyle] = [
        BackgroundStyle(top: RGBColor(hex: 0x5B8DEF), bottom: RGBColor(hex: 0x2C3E91)),
        BackgroundStyle(top: RGBColor(hex: 0xF7B267), bottom: RGBColor(hex: 0xE4572E)),
        BackgroundStyle(top: RGBColor(hex: 0x7FD1AE), bottom: RGBColor(hex: 0x1E7F6E)),
        BackgroundStyle(top: RGBColor(hex: 0xD3B8F2), bottom: RGBColor(hex: 0x6A4C93)),
        BackgroundStyle(top: RGBColor(hex: 0x3A3F47), bottom: RGBColor(hex: 0x16181C)),
        BackgroundStyle(top: RGBColor(hex: 0xF2F2F2), bottom: RGBColor(hex: 0xD6D6D6)),
    ]

    static let names: [LocalizedStringResource] = ["Blue", "Sunset", "Green", "Purple", "Graphite", "Silver"]
}

enum WebcamShape: String, Codable, CaseIterable, Identifiable {
    case circle
    case rectangle

    var id: String { rawValue }
}

enum KeystrokePosition: String, Codable, CaseIterable, Identifiable {
    case bottom
    case top
    case bottomLeading
    case bottomTrailing

    var id: String { rawValue }
}

enum Corner: String, Codable, CaseIterable, Identifiable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    var id: String { rawValue }
    var isTop: Bool { self == .topLeading || self == .topTrailing }
    var isLeading: Bool { self == .topLeading || self == .bottomLeading }
}

struct RecordingEdits: Codable, Equatable {
    static let fileName = "project.json"
    static let minimumLength = 0.5

    var trimStart: Double = 0
    var trimEnd: Double?
    var showsBackground = true
    var background = BackgroundStyle.presets[0]
    var padding = 0.08
    var cornerRadius = 0.02
    var shadow = 0.5
    var showsCursor = true
    var cursorScale = 1.5
    var cursorSmoothing = 0.5
    var showsClicks = true
    var zooms: [ZoomSegment] = []
    var autoZoomApplied = false
    var showsKeystrokes = true
    var keystrokeMode = KeystrokeMode.all
    var keystrokeOpacity = 1.0
    var keystrokeSize = 1.0
    var keystrokePosition = KeystrokePosition.bottom
    var cursorOpacity = 1.0
    var blurs: [BlurRegion] = []
    var showsWebcam = true
    var webcamCorner = Corner.bottomTrailing
    var webcamSize = 0.24
    var webcamShape = WebcamShape.circle

    func end(duration: Double) -> Double { min(trimEnd ?? duration, duration) }

    mutating func setTrimStart(_ value: Double, duration: Double) {
        let end = end(duration: duration)
        trimStart = min(max(0, value), max(0, end - Self.minimumLength))
    }

    mutating func setTrimEnd(_ value: Double, duration: Double) {
        let clamped = max(min(duration, value), min(duration, trimStart + Self.minimumLength))
        trimEnd = clamped >= duration ? nil : clamped
    }

    func save(in folder: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    static func load(from folder: URL) -> RecordingEdits {
        let url = folder.appendingPathComponent(fileName)
        return (try? JSONDecoder().decode(Self.self, from: Data(contentsOf: url))) ?? RecordingEdits()
    }
}

extension RecordingEdits {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = RecordingEdits()
        trimStart = try c.decodeIfPresent(Double.self, forKey: .trimStart) ?? d.trimStart
        trimEnd = try c.decodeIfPresent(Double.self, forKey: .trimEnd)
        showsBackground = try c.decodeIfPresent(Bool.self, forKey: .showsBackground) ?? d.showsBackground
        background = try c.decodeIfPresent(BackgroundStyle.self, forKey: .background) ?? d.background
        padding = try c.decodeIfPresent(Double.self, forKey: .padding) ?? d.padding
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? d.cornerRadius
        shadow = try c.decodeIfPresent(Double.self, forKey: .shadow) ?? d.shadow
        showsCursor = try c.decodeIfPresent(Bool.self, forKey: .showsCursor) ?? d.showsCursor
        cursorScale = try c.decodeIfPresent(Double.self, forKey: .cursorScale) ?? d.cursorScale
        cursorSmoothing = try c.decodeIfPresent(Double.self, forKey: .cursorSmoothing) ?? d.cursorSmoothing
        showsClicks = try c.decodeIfPresent(Bool.self, forKey: .showsClicks) ?? d.showsClicks
        zooms = try c.decodeIfPresent([ZoomSegment].self, forKey: .zooms) ?? d.zooms
        autoZoomApplied = try c.decodeIfPresent(Bool.self, forKey: .autoZoomApplied) ?? d.autoZoomApplied
        showsKeystrokes = try c.decodeIfPresent(Bool.self, forKey: .showsKeystrokes) ?? d.showsKeystrokes
        keystrokeMode = try c.decodeIfPresent(KeystrokeMode.self, forKey: .keystrokeMode) ?? d.keystrokeMode
        keystrokeOpacity = try c.decodeIfPresent(Double.self, forKey: .keystrokeOpacity) ?? d.keystrokeOpacity
        keystrokeSize = try c.decodeIfPresent(Double.self, forKey: .keystrokeSize) ?? d.keystrokeSize
        keystrokePosition = try c.decodeIfPresent(KeystrokePosition.self, forKey: .keystrokePosition) ?? d.keystrokePosition
        cursorOpacity = try c.decodeIfPresent(Double.self, forKey: .cursorOpacity) ?? d.cursorOpacity
        blurs = try c.decodeIfPresent([BlurRegion].self, forKey: .blurs) ?? d.blurs
        showsWebcam = try c.decodeIfPresent(Bool.self, forKey: .showsWebcam) ?? d.showsWebcam
        webcamCorner = try c.decodeIfPresent(Corner.self, forKey: .webcamCorner) ?? d.webcamCorner
        webcamSize = try c.decodeIfPresent(Double.self, forKey: .webcamSize) ?? d.webcamSize
        webcamShape = try c.decodeIfPresent(WebcamShape.self, forKey: .webcamShape) ?? d.webcamShape
    }
}

struct CursorPath {
    static let step = 1.0 / 120

    private let samples: [CGPoint]
    private let firstTime: Double

    init(events: [InputEvent], duration: Double, smoothing: Double) {
        let pointer = events.filter { $0.kind != .key }.sorted { $0.time < $1.time }
        guard let first = pointer.first else {
            samples = []
            firstTime = 0
            return
        }
        firstTime = first.time
        let omega = 60 - 52 * min(max(smoothing, 0), 1)
        let count = Int(((max(duration, first.time) - first.time) / Self.step).rounded(.up)) + 1
        var result: [CGPoint] = []
        result.reserveCapacity(count)
        var position = CGPoint(x: first.x, y: first.y)
        var velocity = CGPoint.zero
        var index = 0
        let decay = exp(-omega * Self.step)
        for i in 0..<count {
            let time = first.time + Double(i) * Self.step
            while index + 1 < pointer.count, pointer[index + 1].time <= time { index += 1 }
            let target = CGPoint(x: pointer[index].x, y: pointer[index].y)
            if smoothing <= 0 {
                position = target
            } else {
                for axis in 0..<2 {
                    let offset = axis == 0 ? position.x - target.x : position.y - target.y
                    let speed = axis == 0 ? velocity.x : velocity.y
                    let term = speed + omega * offset
                    let newOffset = (offset + term * Self.step) * decay
                    let newSpeed = (speed - omega * term * Self.step) * decay
                    if axis == 0 {
                        position.x = target.x + newOffset
                        velocity.x = newSpeed
                    } else {
                        position.y = target.y + newOffset
                        velocity.y = newSpeed
                    }
                }
            }
            result.append(position)
        }
        samples = result
    }

    func position(at time: Double) -> CGPoint? {
        guard !samples.isEmpty, time >= firstTime else { return nil }
        let exact = (time - firstTime) / Self.step
        let i = min(Int(exact), samples.count - 1)
        let j = min(i + 1, samples.count - 1)
        let f = CGFloat(exact - Double(i))
        return CGPoint(x: samples[i].x + (samples[j].x - samples[i].x) * f,
                       y: samples[i].y + (samples[j].y - samples[i].y) * f)
    }
}
