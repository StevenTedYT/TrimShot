import AppKit
import ImageIO
import UniformTypeIdentifiers

enum ImageExporter {
    static func defaultFilename(format: ImageFormat, date: Date = Date()) -> String {
        let name = FileNameTemplate.render(AppSettings.shared.screenshotNameFormat, date: date,
                                           fallback: FileNameTemplate.screenshotDefault)
        return "\(name).\(format.fileExtension)"
    }

    static func encode(_ image: CGImage, scale: CGFloat, format: ImageFormat) -> Data? {
        if format == .webp { return WebPEncoder.encode(image) }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.utType.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [
            kCGImagePropertyDPIWidth: 72 * scale,
            kCGImagePropertyDPIHeight: 72 * scale,
        ]
        if format == .jpeg { props[kCGImageDestinationLossyCompressionQuality] = 0.9 }
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    /// Saves into the configured folder (Downloads by default) with a unique name.
    @discardableResult
    static func save(_ image: CGImage, scale: CGFloat, directory: URL? = nil) throws -> URL {
        let format = AppSettings.shared.imageFormat
        guard var data = encode(image, scale: scale, format: format) else {
            throw NSError(domain: "TrimShot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode image"])
        }
        if format == .png, AppSettings.shared.compressScreenshots,
           let compressed = ImageCompressor.palettePNG(image, scale: scale)?.data, compressed.count < data.count {
            data = compressed
        }
        return try save(data: data, format: format, directory: directory)
    }

    @discardableResult
    static func save(data: Data, format: ImageFormat, directory: URL? = nil) throws -> URL {
        let folder = directory ?? AppSettings.shared.saveDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = defaultFilename(format: format)
        var url = folder.appendingPathComponent(name)
        var counter = 2
        while FileManager.default.fileExists(atPath: url.path) {
            let base = (name as NSString).deletingPathExtension
            url = folder.appendingPathComponent("\(base) (\(counter)).\(format.fileExtension)")
            counter += 1
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    @MainActor
    static func revealIfWanted(_ url: URL) {
        if AppSettings.shared.showScreenshotsInFinder { NSWorkspace.shared.activateFileViewerSelecting([url]) }
    }

    static func write(_ image: CGImage, scale: CGFloat, to url: URL, format: ImageFormat) throws {
        guard let data = encode(image, scale: scale, format: format) else {
            throw NSError(domain: "TrimShot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Could not encode image"])
        }
        try data.write(to: url, options: .atomic)
    }

    static func copy(_ image: CGImage, scale: CGFloat) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let size = NSSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let rep = NSBitmapImageRep(cgImage: image)
        rep.size = size
        let nsImage = NSImage(size: size)
        nsImage.addRepresentation(rep)
        pb.writeObjects([nsImage])
        if let png = encode(image, scale: scale, format: .png) {
            pb.setData(png, forType: .png)
        }
    }

    /// Writes a temporary PNG (used for drag & drop out of the overlay).
    static func temporaryFile(for image: CGImage, scale: CGFloat) -> URL? {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TrimShot", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(defaultFilename(format: .png))
        do {
            try write(image, scale: scale, to: url, format: .png)
            return url
        } catch {
            return nil
        }
    }
}
