import CoreGraphics
import Foundation

struct InputEvent: Codable, Equatable {
    enum Kind: String, Codable {
        case move
        case down
        case up
        case key
    }

    var time: Double
    var kind: Kind
    var x: Double
    var y: Double
    var key: String?
}

enum KeystrokeMode: String, Codable, CaseIterable, Identifiable {
    case all
    case shortcuts

    var id: String { rawValue }

    func includes(_ key: String) -> Bool {
        self == .all || key.contains(where: { "⌘⌃⌥".contains($0) })
    }
}

struct RecordingEvents: Codable, Equatable {
    static let fileName = "events.json"

    var captureRect: CGRect
    var events: [InputEvent] = []
    var webcamStart: Double?

    func save(in folder: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: folder.appendingPathComponent(Self.fileName), options: .atomic)
    }

    static func load(from folder: URL) throws -> RecordingEvents {
        try JSONDecoder().decode(Self.self, from: Data(contentsOf: folder.appendingPathComponent(fileName)))
    }
}

enum CaptureMapping {
    static func normalized(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        guard rect.width > 0, rect.height > 0 else { return .zero }
        return CGPoint(x: (point.x - rect.minX) / rect.width, y: (point.y - rect.minY) / rect.height)
    }

    static func cgPoint(fromCocoa point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func pixel(_ normalized: CGPoint, in size: CGSize) -> CGPoint {
        CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
    }
}
