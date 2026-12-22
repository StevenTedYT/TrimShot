import AppKit
import UniformTypeIdentifiers

enum ImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg
    case webp

    var id: String { rawValue }

    var label: String {
        switch self {
        case .png: "PNG"
        case .jpeg: "JPEG"
        case .webp: "WebP"
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        case .webp: "webp"
        }
    }

    var utType: UTType {
        switch self {
        case .png: .png
        case .jpeg: .jpeg
        case .webp: .webP
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    @Published var saveDirectory: URL {
        didSet { defaults.set(saveDirectory.path, forKey: Keys.saveDirectory) }
    }

    @Published var imageFormat: ImageFormat {
        didSet { defaults.set(imageFormat.rawValue, forKey: Keys.imageFormat) }
    }

    @Published var videoCompression: VideoCompression {
        didSet { defaults.set(videoCompression.rawValue, forKey: Keys.videoCompression) }
    }

    @Published var compressScreenshots: Bool {
        didSet { defaults.set(compressScreenshots, forKey: Keys.compressScreenshots) }
    }

    @Published var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: Keys.checkForUpdates) }
    }

    @Published var playSound: Bool {
        didSet { defaults.set(playSound, forKey: Keys.playSound) }
    }

    /// Seconds before the Quick Access overlay closes by itself. 0 = never.
    @Published var autoCloseSeconds: Int {
        didSet { defaults.set(autoCloseSeconds, forKey: Keys.autoClose) }
    }

    @Published var recordingDirectory: URL {
        didSet { defaults.set(recordingDirectory.path, forKey: Keys.recordingDirectory) }
    }

    @Published var showScreenshotsInFinder: Bool {
        didSet { defaults.set(showScreenshotsInFinder, forKey: Keys.showScreenshotsInFinder) }
    }

    @Published var showRecordingsInFinder: Bool {
        didSet { defaults.set(showRecordingsInFinder, forKey: Keys.showRecordingsInFinder) }
    }

    @Published var recordSystemAudio: Bool {
        didSet { defaults.set(recordSystemAudio, forKey: Keys.recordSystemAudio) }
    }

    @Published var recordMicrophone: Bool {
        didSet { defaults.set(recordMicrophone, forKey: Keys.recordMicrophone) }
    }

    @Published var videoFormat: VideoFormat {
        didSet { defaults.set(videoFormat.rawValue, forKey: Keys.videoFormat) }
    }

    @Published var keystrokeMode: KeystrokeMode {
        didSet { defaults.set(keystrokeMode.rawValue, forKey: Keys.keystrokeMode) }
    }

    @Published var screenshotNameFormat: String {
        didSet { defaults.set(screenshotNameFormat, forKey: Keys.screenshotNameFormat) }
    }

    @Published var recordingNameFormat: String {
        didSet { defaults.set(recordingNameFormat, forKey: Keys.recordingNameFormat) }
    }

    @Published var webcamShape: WebcamShape {
        didSet { defaults.set(webcamShape.rawValue, forKey: Keys.webcamShape) }
    }

    @Published var recordCamera: Bool {
        didSet { defaults.set(recordCamera, forKey: Keys.recordCamera) }
    }

    @Published var recordKeystrokes: Bool {
        didSet { defaults.set(recordKeystrokes, forKey: Keys.recordKeystrokes) }
    }

    static let countdownChoices = [0, 3, 5, 10]

    @Published var countdownSeconds: Int {
        didSet { defaults.set(countdownSeconds, forKey: Keys.countdownSeconds) }
    }

    /// Capture shortcuts by `CaptureAction.rawValue`; a missing entry means "no shortcut".
    @Published var hotKeys: [String: HotKey] {
        didSet {
            if let data = try? JSONEncoder().encode(hotKeys) { defaults.set(data, forKey: Keys.hotKeys) }
        }
    }

    static var defaultHotKeys: [String: HotKey] {
        var map: [String: HotKey] = [:]
        for action in CaptureAction.allCases { map[action.rawValue] = action.defaultHotKey }
        return map
    }

    /// Assigns a shortcut, taking it away from any other action that had the same one.
    func setHotKey(_ hotKey: HotKey?, for action: CaptureAction) {
        var map = hotKeys
        if let hotKey {
            for (k, v) in map where v == hotKey && k != action.rawValue { map[k] = nil }
        }
        map[action.rawValue] = hotKey
        hotKeys = map
    }

    private func addRecordHotKeyOnce() {
        guard !defaults.bool(forKey: Keys.addedRecordHotKey) else { return }
        defaults.set(true, forKey: Keys.addedRecordHotKey)
        guard let hotKey = CaptureAction.recordScreen.defaultHotKey,
              hotKeys[CaptureAction.recordScreen.rawValue] == nil,
              !hotKeys.values.contains(hotKey) else { return }
        hotKeys[CaptureAction.recordScreen.rawValue] = hotKey
    }

    private enum Keys {
        static let hotKeys = "captureHotKeys"
        static let saveDirectory = "saveDirectory"
        static let imageFormat = "imageFormat"
        static let playSound = "playSound"
        static let compressScreenshots = "compressScreenshots"
        static let videoCompression = "videoCompression"
        static let checkForUpdates = "checkForUpdates"
        static let autoClose = "autoCloseSeconds"
        static let recordingDirectory = "recordingDirectory"
        static let recordSystemAudio = "recordSystemAudio"
        static let showScreenshotsInFinder = "showScreenshotsInFinder"
        static let showRecordingsInFinder = "showRecordingsInFinder"
        static let recordMicrophone = "recordMicrophone"
        static let recordingCountdown = "recordingCountdown"
        static let countdownSeconds = "countdownSeconds"
        static let recordKeystrokes = "recordKeystrokes"
        static let recordCamera = "recordCamera"
        static let webcamShape = "webcamShape"
        static let screenshotNameFormat = "screenshotNameFormat"
        static let recordingNameFormat = "recordingNameFormat"
        static let keystrokeMode = "keystrokeMode"
        static let videoFormat = "videoFormat"
        static let addedRecordHotKey = "addedRecordHotKey"
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Downloads")
    }

    private init() {
        if let path = defaults.string(forKey: Keys.saveDirectory) {
            saveDirectory = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            saveDirectory = Self.defaultDirectory
        }
        if let path = defaults.string(forKey: Keys.recordingDirectory) {
            recordingDirectory = URL(fileURLWithPath: path, isDirectory: true)
        } else {
            recordingDirectory = Self.defaultDirectory
        }
        showScreenshotsInFinder = defaults.bool(forKey: Keys.showScreenshotsInFinder)
        showRecordingsInFinder = defaults.bool(forKey: Keys.showRecordingsInFinder)
        recordSystemAudio = defaults.object(forKey: Keys.recordSystemAudio) as? Bool ?? true
        recordMicrophone = defaults.object(forKey: Keys.recordMicrophone) as? Bool ?? false
        videoFormat = VideoFormat(rawValue: defaults.string(forKey: Keys.videoFormat) ?? "") ?? .mp4
        keystrokeMode = KeystrokeMode(rawValue: defaults.string(forKey: Keys.keystrokeMode) ?? "") ?? .all
        screenshotNameFormat = defaults.string(forKey: Keys.screenshotNameFormat) ?? FileNameTemplate.screenshotDefault
        recordingNameFormat = defaults.string(forKey: Keys.recordingNameFormat) ?? FileNameTemplate.recordingDefault
        webcamShape = WebcamShape(rawValue: defaults.string(forKey: Keys.webcamShape) ?? "") ?? .circle
        recordCamera = defaults.bool(forKey: Keys.recordCamera)
        recordKeystrokes = defaults.bool(forKey: Keys.recordKeystrokes)
        countdownSeconds = defaults.object(forKey: Keys.countdownSeconds) as? Int
            ?? ((defaults.object(forKey: Keys.recordingCountdown) as? Bool ?? true) ? 3 : 0)
        imageFormat = ImageFormat(rawValue: defaults.string(forKey: Keys.imageFormat) ?? "") ?? .png
        compressScreenshots = defaults.bool(forKey: Keys.compressScreenshots)
        videoCompression = VideoCompression(rawValue: defaults.string(forKey: Keys.videoCompression) ?? "") ?? .off
        checkForUpdates = defaults.object(forKey: Keys.checkForUpdates) as? Bool ?? true
        playSound = defaults.object(forKey: Keys.playSound) as? Bool ?? true
        autoCloseSeconds = defaults.object(forKey: Keys.autoClose) as? Int ?? 0
        if let data = defaults.data(forKey: Keys.hotKeys),
           let stored = try? JSONDecoder().decode([String: HotKey].self, from: data) {
            hotKeys = stored
            addRecordHotKeyOnce()
        } else {
            hotKeys = Self.defaultHotKeys
        }
    }
}
