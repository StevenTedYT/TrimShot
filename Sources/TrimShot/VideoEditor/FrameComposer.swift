import AVFoundation
import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

final class FrameComposer: @unchecked Sendable {
    let sourceSize: CGSize
    private let pixelsPerPoint: CGFloat
    private let events: [InputEvent]
    private let duration: Double
    private let lock = NSLock()
    private var edits: RecordingEdits
    private var cursorPath: CursorPath
    private let clickTimes: [(time: Double, point: CGPoint)]
    private let cursor: (image: CIImage, hotSpot: CGPoint, pointSize: CGSize)

    static let clickDuration = 0.45

    init(sourceSize: CGSize, captureRect: CGRect, events: [InputEvent], duration: Double, edits: RecordingEdits) {
        self.sourceSize = sourceSize
        self.events = events
        self.duration = duration
        self.edits = edits
        pixelsPerPoint = captureRect.width > 0 ? sourceSize.width / captureRect.width : 2
        cursorPath = CursorPath(events: events, duration: duration, smoothing: edits.cursorSmoothing)
        clickTimes = events.filter { $0.kind == .down }.map { ($0.time, CGPoint(x: $0.x, y: $0.y)) }
        let arrow = NSCursor.arrow
        var rect = CGRect(origin: .zero, size: arrow.image.size)
        let cg = arrow.image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        cursor = (cg.map { CIImage(cgImage: $0) } ?? CIImage.empty(), arrow.hotSpot, arrow.image.size)
    }

    func update(_ newEdits: RecordingEdits) {
        lock.lock()
        defer { lock.unlock() }
        if newEdits.cursorSmoothing != edits.cursorSmoothing {
            cursorPath = CursorPath(events: events, duration: duration, smoothing: newEdits.cursorSmoothing)
        }
        edits = newEdits
    }

    func render(_ source: CIImage, time: Double, outputSize: CGSize) -> CIImage {
        lock.lock()
        let edits = edits
        let path = cursorPath
        lock.unlock()

        var content = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        if edits.showsClicks { content = clicks(at: time, cursorScale: edits.cursorScale).composited(over: content) }
        let pointer = path.position(at: time)
        if edits.showsCursor, let pointer {
            content = cursorImage(at: pointer, scale: edits.cursorScale).composited(over: content)
        }
        content = content.cropped(to: CGRect(origin: .zero, size: sourceSize))
        let zoom = ZoomTimeline.state(at: time, segments: edits.zooms, cursor: pointer)
        if zoom.scale > 1.001 {
            let viewport = CGSize(width: sourceSize.width / zoom.scale, height: sourceSize.height / zoom.scale)
            let origin = CGPoint(x: zoom.center.x * sourceSize.width - viewport.width / 2,
                                 y: (1 - zoom.center.y) * sourceSize.height - viewport.height / 2)
            content = content
                .transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
                .transformed(by: CGAffineTransform(scaleX: zoom.scale, y: zoom.scale))
                .cropped(to: CGRect(origin: .zero, size: sourceSize))
        }

        let canvas = CGRect(origin: .zero, size: outputSize)
        let shortSide = min(outputSize.width, outputSize.height)
        let available = canvas.insetBy(dx: shortSide * edits.padding, dy: shortSide * edits.padding)
        let scale = min(available.width / sourceSize.width, available.height / sourceSize.height)
        let frame = CGRect(x: available.midX - sourceSize.width * scale / 2,
                           y: available.midY - sourceSize.height * scale / 2,
                           width: sourceSize.width * scale, height: sourceSize.height * scale)
        content = content.transformed(by: CGAffineTransform(scaleX: scale, y: scale)
            .concatenating(CGAffineTransform(translationX: frame.minX, y: frame.minY)))

        let radius = shortSide * edits.cornerRadius
        let mask = roundedRect(frame, radius: radius, color: .white)
        let rounded = content.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask,
        ])

        var result = background(edits.background, in: canvas)
        if edits.shadow > 0 && edits.padding > 0 {
            let blur = shortSide * 0.04 * edits.shadow
            let shadow = roundedRect(frame, radius: radius, color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.55 * edits.shadow))
                .clampedToExtent()
                .applyingGaussianBlur(sigma: blur)
                .cropped(to: frame.insetBy(dx: -blur * 3, dy: -blur * 3))
                .transformed(by: CGAffineTransform(translationX: 0, y: -shortSide * 0.012 * edits.shadow))
            result = shadow.composited(over: result)
        }
        return rounded.composited(over: result).cropped(to: canvas)
    }

    private func cursorImage(at normalized: CGPoint, scale: Double) -> CIImage {
        let k = pixelsPerPoint * scale
        let imageScale = cursor.image.extent.width / max(cursor.pointSize.width, 1)
        let tip = CGPoint(x: normalized.x * sourceSize.width, y: (1 - normalized.y) * sourceSize.height)
        let origin = CGPoint(x: tip.x - cursor.hotSpot.x * k,
                             y: tip.y - (cursor.pointSize.height - cursor.hotSpot.y) * k)
        return cursor.image
            .transformed(by: CGAffineTransform(scaleX: k / imageScale, y: k / imageScale))
            .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
    }

    private func clicks(at time: Double, cursorScale: Double) -> CIImage {
        var image = CIImage.empty()
        for click in clickTimes where time >= click.time && time < click.time + Self.clickDuration {
            let progress = (time - click.time) / Self.clickDuration
            let radius = (10 + 26 * progress) * pixelsPerPoint * max(cursorScale, 1) * 0.7
            let center = CGPoint(x: click.point.x * sourceSize.width, y: (1 - click.point.y) * sourceSize.height)
            let gradient = CIFilter.radialGradient()
            gradient.center = center
            gradient.radius0 = Float(radius * 0.75)
            gradient.radius1 = Float(radius)
            gradient.color0 = CIColor(red: 0.2, green: 0.5, blue: 1, alpha: 0.45 * (1 - progress))
            gradient.color1 = CIColor(red: 0.2, green: 0.5, blue: 1, alpha: 0)
            if let output = gradient.outputImage {
                image = output.cropped(to: CGRect(x: center.x - radius, y: center.y - radius,
                                                  width: radius * 2, height: radius * 2)).composited(over: image)
            }
        }
        return image
    }

    private func roundedRect(_ rect: CGRect, radius: CGFloat, color: CIColor) -> CIImage {
        let generator = CIFilter.roundedRectangleGenerator()
        generator.extent = rect
        generator.radius = Float(radius)
        generator.color = color
        return generator.outputImage ?? .empty()
    }

    private func background(_ style: BackgroundStyle, in canvas: CGRect) -> CIImage {
        let gradient = CIFilter.linearGradient()
        gradient.point0 = CGPoint(x: canvas.midX, y: canvas.maxY)
        gradient.point1 = CGPoint(x: canvas.midX, y: canvas.minY)
        gradient.color0 = CIColor(red: style.top.red, green: style.top.green, blue: style.top.blue)
        gradient.color1 = CIColor(red: style.bottom.red, green: style.bottom.green, blue: style.bottom.blue)
        return (gradient.outputImage ?? .empty()).cropped(to: canvas)
    }
}

final class RecordingInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let trackID: CMPersistentTrackID
    let composer: FrameComposer

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, composer: FrameComposer) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.composer = composer
        requiredSourceTrackIDs = [NSNumber(value: trackID)]
    }
}

final class RecordingCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB)!])
    private let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    let sourcePixelBufferAttributes: [String: any Sendable]? = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
    ]

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        guard let instruction = request.videoCompositionInstruction as? RecordingInstruction,
              let source = request.sourceFrame(byTrackID: instruction.trackID),
              let output = request.renderContext.newPixelBuffer() else {
            request.finish(with: RecordingError.writerFailed)
            return
        }
        let size = request.renderContext.size
        let image = instruction.composer.render(CIImage(cvPixelBuffer: source),
                                                time: request.compositionTime.seconds, outputSize: size)
        context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        request.finish(withComposedVideoFrame: output)
    }
}

extension FrameComposer {
    func videoComposition(trackID: CMPersistentTrackID, duration: CMTime, renderSize: CGSize) -> AVVideoComposition {
        var configuration = AVVideoComposition.Configuration()
        configuration.customVideoCompositorClass = RecordingCompositor.self
        configuration.frameDuration = CMTime(value: 1, timescale: 60)
        configuration.renderSize = CGSize(width: Int(renderSize.width) & ~1, height: Int(renderSize.height) & ~1)
        configuration.instructions = [RecordingInstruction(timeRange: CMTimeRange(start: .zero, duration: duration),
                                                           trackID: trackID, composer: self)]
        return AVVideoComposition(configuration: configuration)
    }
}
