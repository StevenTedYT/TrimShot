import Foundation

enum FileNameTemplate {
    static let screenshotDefault = "TrimShot {date} at {time}"
    static let recordingDefault = "TrimShot Recording {date} at {time}"
    static let tokens = ["{date}", "{time}", "{year}", "{month}", "{day}", "{hour}", "{minute}", "{second}"]

    static func render(_ template: String, date: Date, fallback: String) -> String {
        let calendar = Calendar(identifier: .gregorian)
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ value: Int?) -> String { String(format: "%02d", value ?? 0) }
        let year = String(c.year ?? 0)
        let values: [String: String] = [
            "{date}": "\(year)-\(two(c.month))-\(two(c.day))",
            "{time}": "\(two(c.hour)).\(two(c.minute)).\(two(c.second))",
            "{year}": year, "{month}": two(c.month), "{day}": two(c.day),
            "{hour}": two(c.hour), "{minute}": two(c.minute), "{second}": two(c.second),
        ]
        var name = template
        for (token, value) in values { name = name.replacingOccurrences(of: token, with: value) }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? render(fallback, date: date, fallback: fallback) : name
    }
}
