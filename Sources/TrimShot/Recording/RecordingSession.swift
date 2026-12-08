import AVFoundation
import ScreenCaptureKit

struct RecordingTarget {
    let filter: SCContentFilter
    let sourceRect: CGRect?
    let pixelSize: CGSize
}

final class RecordingSession: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let url: URL
    var onStreamStopped: ((Error) -> Void)?

    private let queue = DispatchQueue(label: "com.trimshot.recording")
    private var stream: SCStream!
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let systemAudioInput: AVAssetWriterInput?
    private let microphoneInput: AVAssetWriterInput?

    private var startTime: CMTime?
    private var pausedAt: CMTime?
    private var pausedDuration: CMTime = .zero

    init(target: RecordingTarget, systemAudio: Bool, microphone: Bool, url: URL) throws {
        self.url = url
        let width = Self.even(target.pixelSize.width)
        let height = Self.even(target.pixelSize.height)

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        if let rect = target.sourceRect { config.sourceRect = rect }
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.showsCursor = false
        config.queueDepth = 8
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.capturesAudio = systemAudio
        config.excludesCurrentProcessAudio = true
        config.captureMicrophone = microphone
        config.sampleRate = 48_000
        config.channelCount = 2

        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: width * height * 6,
                AVVideoExpectedSourceFrameRateKey: 60,
                AVVideoAllowFrameReorderingKey: false,
            ],
        ])
        videoInput.expectsMediaDataInRealTime = true
        writer.add(videoInput)
        systemAudioInput = systemAudio ? Self.audioInput(for: writer) : nil
        microphoneInput = microphone ? Self.audioInput(for: writer) : nil

        super.init()
        stream = SCStream(filter: target.filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if systemAudio { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
        if microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
    }

    private static func audioInput(for writer: AVAssetWriter) -> AVAssetWriterInput {
        let input = AVAssetWriterInput(mediaType: .audio, outputSettings: [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVEncoderBitRateKey: 192_000,
        ])
        input.expectsMediaDataInRealTime = true
        writer.add(input)
        return input
    }

    private static func even(_ value: CGFloat) -> Int { max(2, Int(value.rounded()) & ~1) }

    static var now: CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func start() async throws {
        guard writer.startWriting() else { throw writer.error ?? RecordingError.writerFailed }
        try await stream.startCapture()
    }

    func pause() {
        queue.async { if self.pausedAt == nil { self.pausedAt = Self.now } }
    }

    func resume() {
        queue.async {
            guard let pausedAt = self.pausedAt else { return }
            self.pausedDuration = self.pausedDuration + (Self.now - pausedAt)
            self.pausedAt = nil
        }
    }

    func mediaTime(atHostTime time: CMTime) -> CMTime? {
        queue.sync {
            guard let startTime, pausedAt == nil else { return nil }
            return time - startTime - pausedDuration
        }
    }

    func stop() async throws -> URL {
        try? await stream.stopCapture()
        let end = Self.now
        let started: Bool = await withCheckedContinuation { continuation in
            queue.async {
                guard self.startTime != nil else {
                    self.writer.cancelWriting()
                    continuation.resume(returning: false)
                    return
                }
                let stopTime = self.pausedAt ?? end
                self.writer.endSession(atSourceTime: stopTime - self.pausedDuration)
                [self.videoInput, self.systemAudioInput, self.microphoneInput].compactMap { $0 }.forEach {
                    $0.markAsFinished()
                }
                self.writer.finishWriting { continuation.resume(returning: true) }
            }
        }
        guard started else { throw RecordingError.noFrames }
        if writer.status == .failed { throw writer.error ?? RecordingError.writerFailed }
        return url
    }

    // MARK: - SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, pausedAt == nil, writer.status == .writing else { return }
        switch type {
        case .screen:
            guard Self.isCompleteFrame(sampleBuffer) else { return }
            if startTime == nil {
                startTime = sampleBuffer.presentationTimeStamp
                writer.startSession(atSourceTime: .zero)
            }
            append(sampleBuffer, to: videoInput)
        case .audio:
            if let systemAudioInput { append(sampleBuffer, to: systemAudioInput) }
        case .microphone:
            if let microphoneInput { append(sampleBuffer, to: microphoneInput) }
        @unknown default:
            break
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onStreamStopped?(error)
    }

    private func append(_ sampleBuffer: CMSampleBuffer, to input: AVAssetWriterInput) {
        guard let startTime, input.isReadyForMoreMediaData,
              let retimed = sampleBuffer.shifted(by: startTime + pausedDuration),
              retimed.presentationTimeStamp >= .zero else { return }
        input.append(retimed)
    }

    private static func isCompleteFrame(_ sampleBuffer: CMSampleBuffer) -> Bool {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int else { return false }
        return SCFrameStatus(rawValue: raw) == .complete
    }
}

enum RecordingError: LocalizedError {
    case noFrames
    case writerFailed
    case noDisplay

    var errorDescription: String? {
        switch self {
        case .noFrames: return String(localized: "Nothing was recorded.")
        case .writerFailed: return String(localized: "The video file couldn’t be written.")
        case .noDisplay: return String(localized: "The display to record wasn’t found.")
        }
    }
}

private extension CMSampleBuffer {
    func shifted(by offset: CMTime) -> CMSampleBuffer? {
        var count: CMItemCount = 0
        CMSampleBufferGetSampleTimingInfoArray(self, entryCount: 0, arrayToFill: nil, entriesNeededOut: &count)
        var timings = [CMSampleTimingInfo](repeating: CMSampleTimingInfo(), count: count)
        CMSampleBufferGetSampleTimingInfoArray(self, entryCount: count, arrayToFill: &timings, entriesNeededOut: &count)
        for i in timings.indices {
            timings[i].presentationTimeStamp = timings[i].presentationTimeStamp - offset
            timings[i].decodeTimeStamp = .invalid
        }
        var copy: CMSampleBuffer?
        CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: self, sampleTimingEntryCount: count,
                                              sampleTimingArray: &timings, sampleBufferOut: &copy)
        return copy
    }
}
