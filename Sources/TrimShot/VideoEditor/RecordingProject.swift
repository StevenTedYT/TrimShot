import Foundation
import UniformTypeIdentifiers

/// A recording project is a `.trimshot` package: a folder Finder shows as one file, holding `raw.mov`,
/// `events.json`, `webcam.mov` and `project.json`. Double-clicking it opens the video editor.
///
/// New recordings start as a working copy in Application Support, so nothing lands in the recordings
/// folder until people export the video or save the project.
enum RecordingProject {
    static let fileExtension = "trimshot"
    static let utType = UTType(exportedAs: "com.trimshot.project", conformingTo: .package)
    static let rawFileName = "raw.mov"

    /// Where unsaved recordings live while their editor is open.
    static var workingDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent("TrimShot/Recordings", isDirectory: true)
    }

    /// A `.trimshot` package, or a pre-1.3 recording folder: anything with a `raw.mov` inside.
    static func isProject(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent(rawFileName).path)
    }

    static func isWorkingCopy(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(workingDirectory.standardizedFileURL.path + "/")
    }

    /// The name people see: the package name without `.trimshot`.
    static func name(of url: URL) -> String {
        url.pathExtension == fileExtension ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
    }

    static func makeWorkingCopy(named name: String) throws -> URL {
        let directory = workingDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory.appendingPathComponent("\(name).\(fileExtension)", isDirectory: true)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name) (\(counter)).\(fileExtension)", isDirectory: true)
            counter += 1
        }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Copies a project to `destination`, replacing what is there (the save panel already asked).
    static func copy(_ project: URL, to destination: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path) { try manager.removeItem(at: destination) }
        try manager.copyItem(at: project, to: destination)
    }

    /// Remembers whether "Also export the video" was ticked in the Save Project panel.
    static var exportsWithSave: Bool {
        get { UserDefaults.standard.object(forKey: "exportVideoWithProject") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "exportVideoWithProject") }
    }
}
