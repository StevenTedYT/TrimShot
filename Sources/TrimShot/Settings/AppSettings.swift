import AppKit
import UniformTypeIdentifiers

enum ImageFormat: String, CaseIterable, Identifiable {
    case png
    case jpeg

    var id: String { rawValue }
    var label: String { self == .png ? "PNG" : "JPEG" }
    var fileExtension: String { self == .png ? "png" : "jpg" }
    var utType: UTType { self == .png ? .png : .jpeg }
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

    @Published var playSound: Bool {
        didSet { defaults.set(playSound, forKey: Keys.playSound) }
    }

    /// Seconds before the Quick Access overlay closes by itself. 0 = never.
    @Published var autoCloseSeconds: Int {
        didSet { defaults.set(autoCloseSeconds, forKey: Keys.autoClose) }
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

    private enum Keys {
        static let hotKeys = "captureHotKeys"
        static let saveDirectory = "saveDirectory"
        static let imageFormat = "imageFormat"
        static let playSound = "playSound"
        static let autoClose = "autoCloseSeconds"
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
        imageFormat = ImageFormat(rawValue: defaults.string(forKey: Keys.imageFormat) ?? "") ?? .png
        playSound = defaults.object(forKey: Keys.playSound) as? Bool ?? true
        autoCloseSeconds = defaults.object(forKey: Keys.autoClose) as? Int ?? 0
        if let data = defaults.data(forKey: Keys.hotKeys),
           let stored = try? JSONDecoder().decode([String: HotKey].self, from: data) {
            hotKeys = stored
        } else {
            hotKeys = Self.defaultHotKeys
        }
    }
}
