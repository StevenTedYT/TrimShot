import CoreGraphics
import Foundation

protocol TimelineSegment: Identifiable where ID == UUID {
    static var allowsOverlap: Bool { get }
    var start: Double { get set }
    var end: Double { get set }
}

extension TimelineSegment {
    var length: Double { end - start }
}

struct ZoomSegment: Codable, Equatable, TimelineSegment {
    static let allowsOverlap = false

    var id = UUID()
    var start: Double
    var end: Double
    var scale: Double = 2
    var center: CGPoint?
}

enum SmartZoom {
    static let leadIn = 0.5
    static let holdAfter = 1.2
    static let minimumLength = 1.5
    static let clusterGap = 1.5
    static let clusterDistance = 0.25
    static let mergeGap = 0.4

    static func segments(from events: [InputEvent], duration: Double) -> [ZoomSegment] {
        let activity = events.filter { $0.kind == .down || $0.kind == .key }.sorted { $0.time < $1.time }
        var clusters: [[InputEvent]] = []
        for event in activity {
            if let last = clusters.last?.last,
               event.time - last.time <= clusterGap,
               hypot(event.x - last.x, event.y - last.y) <= clusterDistance {
                clusters[clusters.count - 1].append(event)
            } else {
                clusters.append([event])
            }
        }

        var result: [ZoomSegment] = []
        for cluster in clusters {
            guard let first = cluster.first, let last = cluster.last else { continue }
            var start = max(0, first.time - leadIn)
            var end = min(duration, last.time + holdAfter)
            if end - start < minimumLength {
                end = min(duration, start + minimumLength)
                start = max(0, end - minimumLength)
            }
            guard end > start else { continue }
            let typing = cluster.allSatisfy { $0.kind == .key }
            let center = CGPoint(x: cluster.map(\.x).reduce(0, +) / Double(cluster.count),
                                 y: cluster.map(\.y).reduce(0, +) / Double(cluster.count))
            let segment = ZoomSegment(start: start, end: end, scale: typing ? 1.8 : 2, center: center)
            if let previous = result.last, segment.start - previous.end <= mergeGap {
                let total = previous.length + segment.length
                let a = previous.center ?? center
                let mergedCenter = CGPoint(x: (a.x * previous.length + center.x * segment.length) / total,
                                           y: (a.y * previous.length + center.y * segment.length) / total)
                result[result.count - 1].end = max(previous.end, segment.end)
                result[result.count - 1].center = mergedCenter
                result[result.count - 1].scale = max(previous.scale, segment.scale)
            } else {
                result.append(segment)
            }
        }
        return result
    }
}

enum ZoomTimeline {
    static let transition = 0.35

    static func state(at time: Double, segments: [ZoomSegment], cursor: CGPoint?) -> (scale: Double, center: CGPoint) {
        guard let segment = segments.first(where: { time >= $0.start && time <= $0.end }) else {
            return (1, CGPoint(x: 0.5, y: 0.5))
        }
        let ramp = min(transition, segment.length / 2)
        let inProgress = ramp > 0 ? min(1, (time - segment.start) / ramp) : 1
        let outProgress = ramp > 0 ? min(1, (segment.end - time) / ramp) : 1
        let amount = smoothstep(min(inProgress, outProgress))
        let scale = 1 + (segment.scale - 1) * amount
        let target = segment.center ?? cursor ?? CGPoint(x: 0.5, y: 0.5)
        return (scale, clampedCenter(target, scale: scale))
    }

    static func clampedCenter(_ point: CGPoint, scale: Double) -> CGPoint {
        let half = 0.5 / max(scale, 1)
        return CGPoint(x: min(max(point.x, half), 1 - half), y: min(max(point.y, half), 1 - half))
    }

    static func smoothstep(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

extension Array where Element: TimelineSegment {
    static var minimumZoomLength: Double { 0.5 }

    private func neighbours(of index: Int, duration: Double) -> (lower: Double, upper: Double) {
        if Element.allowsOverlap { return (0, duration) }
        let sorted = enumerated().sorted { $0.element.start < $1.element.start }
        let position = sorted.firstIndex { $0.offset == index } ?? 0
        let lower = position > 0 ? sorted[position - 1].element.end : 0
        let upper = position + 1 < sorted.count ? sorted[position + 1].element.start : duration
        return (lower, upper)
    }

    mutating func move(_ id: UUID, to start: Double, duration: Double) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        let bounds = neighbours(of: i, duration: duration)
        let length = self[i].length
        let newStart = Swift.min(Swift.max(start, bounds.lower), Swift.max(bounds.lower, bounds.upper - length))
        self[i].start = newStart
        self[i].end = Swift.min(newStart + length, bounds.upper)
    }

    static func lanes(for items: [Element]) -> [UUID: Int] {
        var laneEnds: [Double] = []
        var result: [UUID: Int] = [:]
        for item in items.sorted(by: { $0.start < $1.start }) {
            if let lane = laneEnds.firstIndex(where: { $0 <= item.start }) {
                laneEnds[lane] = item.end
                result[item.id] = lane
            } else {
                laneEnds.append(item.end)
                result[item.id] = laneEnds.count - 1
            }
        }
        return result
    }

    mutating func setStart(_ id: UUID, to time: Double, duration: Double) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        let bounds = neighbours(of: i, duration: duration)
        self[i].start = Swift.min(Swift.max(time, bounds.lower), self[i].end - Self.minimumZoomLength)
    }

    mutating func setEnd(_ id: UUID, to time: Double, duration: Double) {
        guard let i = firstIndex(where: { $0.id == id }) else { return }
        let bounds = neighbours(of: i, duration: duration)
        self[i].end = Swift.max(Swift.min(time, bounds.upper), self[i].start + Self.minimumZoomLength)
    }

    @discardableResult
    mutating func insertSegment(at time: Double, duration: Double, length: Double,
                                make: (Double, Double) -> Element) -> UUID? {
        guard Element.allowsOverlap || !contains(where: { time >= $0.start && time < $0.end }) else { return nil }
        let next = Element.allowsOverlap ? duration : filter { $0.start > time }.map(\.start).min() ?? duration
        let end = Swift.min(time + length, next)
        guard end - time >= Self.minimumZoomLength else { return nil }
        let segment = make(time, end)
        append(segment)
        sort { $0.start < $1.start }
        return segment.id
    }
}

extension Array where Element == ZoomSegment {
    @discardableResult
    mutating func insertZoom(at time: Double, duration: Double, length: Double = 2) -> UUID? {
        insertSegment(at: time, duration: duration, length: length) { ZoomSegment(start: $0, end: $1) }
    }
}

enum KeystrokeOverlay {
    static let hold = 1.5
    static let fade = 0.3
    static let groupGap = 1.0
    static let maxKeys = 16

    static func label(at time: Double, keys: [InputEvent]) -> (text: String, opacity: Double)? {
        guard let lastIndex = keys.lastIndex(where: { $0.time <= time }) else { return nil }
        let age = time - keys[lastIndex].time
        guard age < hold + fade else { return nil }
        var firstIndex = lastIndex
        while firstIndex > 0, lastIndex - firstIndex + 1 < maxKeys,
              keys[firstIndex].time - keys[firstIndex - 1].time <= groupGap {
            firstIndex -= 1
        }
        var text = ""
        var lastWasPlain = false
        for event in keys[firstIndex...lastIndex] {
            guard let raw = event.key else { continue }
            let key = raw == "␣" ? " " : raw
            let isPlain = key.count == 1 && !"↩⌤⇥⌫⌦⎋←→↑↓↖↘⇞⇟".contains(key)
            if !text.isEmpty && !(isPlain && lastWasPlain) { text += " " }
            text += key
            lastWasPlain = isPlain
        }
        guard !text.isEmpty else { return nil }
        let opacity = age <= hold ? 1 : max(0, 1 - (age - hold) / fade)
        return (text.trimmingCharacters(in: .whitespaces), opacity)
    }
}
