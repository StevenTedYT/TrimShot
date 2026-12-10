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
    private let keys: [InputEvent]
    private let shortcutKeys: [InputEvent]
    private var keyImages: [String: CIImage] = [:]

    static let clickDuration = 0.45

    init(sourceSize: CGSize, captureRect: CGRect, events: [InputEvent], duration: Double, edits: RecordingEdits) {
        self.sourceSize = sourceSize
        self.events = events
        self.duration = duration
        self.edits = edits
        pixelsPerPoint = captureRect.width > 0 ? sourceSize.width / captureRect.width : 2
        cursorPath = CursorPath(events: events, duration: duration, smoothing: edits.cursorSmoothing)
        clickTimes = events.filter { $0.kind == .down }.map { ($0.time, CGPoint(x: $0.x, y: $0.y)) }
        keys = events.filter { $0.kind == .key }.sorted { $0.time < $1.time }
        shortcutKeys = keys.filter { KeystrokeMode.shortcuts.includes($0.key ?? "") }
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

    func render(_ source: CIImage, webcam: CIImage? = nil, time: Double, outputSize: CGSize) -> CIImage {
        lock.lock()
        let edits = edits
        let path = cursorPath
        lock.unlock()

        var content = source.transformed(by: CGAffineTransform(translationX: -source.extent.minX, y: -source.extent.minY))
        for region in edits.blurs where time >= region.start && time <= region.end {
            content = censored(content, region: region, time: time)
        }
        if edits.showsClicks { content = clicks(at: time, cursorScale: edits.cursorScale).composited(over: content) }
        let pointer = path.position(at: time)
        if edits.showsCursor, let pointer {
            content = cursorImage(at: pointer, scale: edits.cursorScale)
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: edits.cursorOpacity)])
                .composited(over: content)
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
        let padding = edits.showsBackground ? edits.padding : 0
        let available = canvas.insetBy(dx: shortSide * padding, dy: shortSide * padding)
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

        // Without a background the video fills the frame and what's left around it (rounded corners) stays transparent.
        var result = edits.showsBackground ? background(edits.background, in: canvas)
                                           : CIImage(color: .clear).cropped(to: canvas)
        if edits.showsBackground && edits.shadow > 0 && padding > 0 {
            let blur = shortSide * 0.04 * edits.shadow
            let shadow = softShadow(frame, radius: radius, blur: blur, alpha: 0.45 * edits.shadow)
                .transformed(by: CGAffineTransform(translationX: 0, y: -shortSide * 0.012 * edits.shadow))
            result = shadow.composited(over: result)
        }
        result = rounded.composited(over: result)
        if edits.showsKeystrokes,
           let label = KeystrokeOverlay.label(at: time, keys: edits.keystrokeMode == .all ? keys : shortcutKeys) {
            result = keystrokeImage(label.text, opacity: label.opacity * edits.keystrokeOpacity, edits: edits, canvas: canvas)
                .composited(over: result)
        }
        if edits.showsWebcam, let webcam {
            result = webcamBubble(webcam, edits: edits, canvas: canvas).composited(over: result)
        }
        return result.cropped(to: canvas)
    }

    private func webcamBubble(_ frame: CIImage, edits: RecordingEdits, canvas: CGRect) -> CIImage {
        let shortSide = min(canvas.width, canvas.height)
        let height = shortSide * edits.webcamSize
        let width = edits.webcamShape == .circle ? height : height * 16 / 9
        let radius = edits.webcamShape == .circle ? height / 2 : height * 0.12
        let margin = shortSide * 0.04
        let aspect = width / height
        let source = frame.extent
        let cropWidth = min(source.width, source.height * aspect)
        let cropHeight = cropWidth / aspect
        let cropped = frame.cropped(to: CGRect(x: source.midX - cropWidth / 2, y: source.midY - cropHeight / 2,
                                               width: cropWidth, height: cropHeight))
        let scale = width / cropWidth
        let x = edits.webcamCorner.isLeading ? canvas.minX + margin : canvas.maxX - margin - width
        let y = edits.webcamCorner.isTop ? canvas.maxY - margin - height : canvas.minY + margin
        let bubble = CGRect(x: x, y: y, width: width, height: height)
        let placed = cropped
            .transformed(by: CGAffineTransform(translationX: -cropped.extent.midX, y: -cropped.extent.midY))
            .transformed(by: CGAffineTransform(scaleX: -scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: bubble.midX, y: bubble.midY))
        let mask = roundedRect(bubble, radius: radius, color: .white)
        let clipped = placed.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask,
        ])
        let border = CIFilter.roundedRectangleStrokeGenerator()
        border.extent = bubble
        border.radius = Float(radius)
        border.width = Float(max(2, height * 0.025))
        border.color = CIColor(red: 1, green: 1, blue: 1, alpha: 0.9)
        let blur = height * 0.06
        let shadow = softShadow(bubble, radius: radius, blur: blur, alpha: 0.35)
            .transformed(by: CGAffineTransform(translationX: 0, y: -height * 0.03))
        return (border.outputImage ?? .empty()).composited(over: clipped.composited(over: shadow))
    }

    private func keystrokeImage(_ text: String, opacity: Double, edits: RecordingEdits, canvas: CGRect) -> CIImage {
        let shortSide = min(canvas.width, canvas.height)
        let fontSize = (shortSide * 0.04 * edits.keystrokeSize).rounded()
        let cacheKey = "\(fontSize)|\(text)"
        lock.lock()
        var image = keyImages[cacheKey]
        lock.unlock()
        if image == nil {
            image = Self.renderLabel(text, fontSize: fontSize)
            lock.lock()
            if keyImages.count > 200 { keyImages.removeAll() }
            keyImages[cacheKey] = image
            lock.unlock()
        }
        guard let label = image else { return .empty() }
        let margin = shortSide * 0.07
        let size = label.extent.size
        let origin: CGPoint
        switch edits.keystrokePosition {
        case .bottom: origin = CGPoint(x: canvas.midX - size.width / 2, y: canvas.minY + margin)
        case .top: origin = CGPoint(x: canvas.midX - size.width / 2, y: canvas.maxY - margin - size.height)
        case .bottomLeading: origin = CGPoint(x: canvas.minX + margin, y: canvas.minY + margin)
        case .bottomTrailing: origin = CGPoint(x: canvas.maxX - margin - size.width, y: canvas.minY + margin)
        }
        return label
            .transformed(by: CGAffineTransform(translationX: origin.x, y: origin.y))
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: opacity)])
    }

    private static func renderLabel(_ text: String, fontSize: CGFloat) -> CIImage? {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
        ]
        let string = NSAttributedString(string: text, attributes: attributes)
        let textSize = string.size()
        let padH = fontSize * 0.7, padV = fontSize * 0.4
        let size = CGSize(width: ceil(textSize.width + padH * 2), height: ceil(textSize.height + padV * 2))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let rect = CGRect(origin: .zero, size: size)
        context.addPath(CGPath(roundedRect: rect, cornerWidth: size.height * 0.3, cornerHeight: size.height * 0.3, transform: nil))
        context.setFillColor(CGColor(gray: 0, alpha: 0.72))
        context.fillPath()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        string.draw(at: CGPoint(x: padH, y: padV))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { CIImage(cgImage: $0) }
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

    private func censored(_ content: CIImage, region: BlurRegion, time: Double) -> CIImage {
        let n = region.rect(at: time)
        let area = CGRect(x: n.minX * sourceSize.width, y: (1 - n.maxY) * sourceSize.height,
                          width: n.width * sourceSize.width, height: n.height * sourceSize.height)
            .intersection(CGRect(origin: .zero, size: sourceSize))
        guard !area.isEmpty else { return content }
        let strength = min(sourceSize.width, sourceSize.height) * region.intensity
        let hidden: CIImage
        switch region.style {
        case .blur:
            hidden = content.clampedToExtent().applyingGaussianBlur(sigma: max(6, strength * 0.03))
        case .pixelate:
            hidden = content.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                kCIInputScaleKey: max(8, strength * 0.04),
                kCIInputCenterKey: CIVector(x: area.minX, y: area.minY),
            ])
        }
        return hidden.cropped(to: area).composited(over: content)
    }

    private func softShadow(_ rect: CGRect, radius: CGFloat, blur: CGFloat, alpha: Double) -> CIImage {
        let area = rect.insetBy(dx: -blur * 3, dy: -blur * 3)
        return roundedRect(rect, radius: radius, color: CIColor(red: 0, green: 0, blue: 0, alpha: alpha))
            .composited(over: CIImage(color: .clear).cropped(to: area))
            .clampedToExtent()
            .applyingGaussianBlur(sigma: blur)
            .cropped(to: area)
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
    let webcamTrackID: CMPersistentTrackID?
    let composer: FrameComposer

    init(timeRange: CMTimeRange, trackID: CMPersistentTrackID, webcamTrackID: CMPersistentTrackID?, composer: FrameComposer) {
        self.timeRange = timeRange
        self.trackID = trackID
        self.webcamTrackID = webcamTrackID
        self.composer = composer
        requiredSourceTrackIDs = [trackID, webcamTrackID].compactMap { $0 }.map { NSNumber(value: $0) }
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
        let webcam = instruction.webcamTrackID.flatMap { request.sourceFrame(byTrackID: $0) }.map { CIImage(cvPixelBuffer: $0) }
        let image = instruction.composer.render(CIImage(cvPixelBuffer: source), webcam: webcam,
                                                time: request.compositionTime.seconds, outputSize: size)
        context.render(image, to: output, bounds: CGRect(origin: .zero, size: size), colorSpace: colorSpace)
        request.finish(withComposedVideoFrame: output)
    }
}

extension FrameComposer {
    func videoComposition(trackID: CMPersistentTrackID, webcamTrackID: CMPersistentTrackID?, duration: CMTime,
                          renderSize: CGSize, frameRate: Int32 = 60) -> AVVideoComposition {
        var configuration = AVVideoComposition.Configuration()
        configuration.customVideoCompositorClass = RecordingCompositor.self
        configuration.frameDuration = CMTime(value: 1, timescale: frameRate)
        configuration.renderSize = CGSize(width: Int(renderSize.width) & ~1, height: Int(renderSize.height) & ~1)
        configuration.instructions = [RecordingInstruction(timeRange: CMTimeRange(start: .zero, duration: duration),
                                                           trackID: trackID, webcamTrackID: webcamTrackID,
                                                           composer: self)]
        return AVVideoComposition(configuration: configuration)
    }
}
