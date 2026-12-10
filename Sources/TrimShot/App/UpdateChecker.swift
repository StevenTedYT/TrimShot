import AppKit
import Foundation

enum RemoteVersion {
    static func parse(infoPlist data: Data) -> String? {
        let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        return plist?["CFBundleShortVersionString"] as? String
    }
}

enum VersionNumber {
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = parts(candidate), b = parts(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func parts(_ version: String) -> [Int] {
        let trimmed = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let core = trimmed.split(separator: "-").first.map(String.init) ?? trimmed
        return core.split(separator: ".").map { Int($0) ?? 0 }
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(String)
        case failed
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastCheck: Date?

    static let versionURL = URL(string: "https://raw.githubusercontent.com/StevenTedYT/TrimShot/main/Resources/Info.plist")!
    static let projectURL = URL(string: "https://github.com/StevenTedYT/TrimShot")!
    private static let lastCheckKey = "lastUpdateCheck"
    private static let interval: TimeInterval = 24 * 60 * 60

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    private init() {
        lastCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    func checkInBackgroundIfDue() {
        guard AppSettings.shared.checkForUpdates else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < Self.interval { return }
        Task { await check() }
    }

    func check() async {
        guard state != .checking else { return }
        state = .checking
        var request = URLRequest(url: Self.sourceURL)
        request.setValue("TrimShot", forHTTPHeaderField: "User-Agent")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw URLError(.badServerResponse)
            }
            guard let latest = RemoteVersion.parse(infoPlist: data) else { throw URLError(.cannotParseResponse) }
            state = VersionNumber.isNewer(latest, than: currentVersion) ? .available(latest) : .upToDate
            lastCheck = Date()
            UserDefaults.standard.set(lastCheck, forKey: Self.lastCheckKey)
        } catch {
            state = .failed
        }
    }

    func openUpdate() {
        NSWorkspace.shared.open(Self.projectURL)
    }

    private static var sourceURL: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["TRIMSHOT_UPDATE_URL"].flatMap(URL.init(string:)) {
            return override
        }
        #endif
        return versionURL
    }
}
