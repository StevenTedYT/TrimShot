import AppKit
import Vision

/// "Capture Text": copies the QR/barcode payload if there is one, otherwise all visible text.
enum SmartCopy {
    enum Outcome {
        case codes([String])
        case text(String)
        case nothing
    }

    static func analyze(_ image: CGImage) -> Outcome {
        let barcodes = VNDetectBarcodesRequest()
        let text = TextRecognizer.makeRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        try? handler.perform([barcodes, text])

        var payloads: [String] = []
        for result in barcodes.results ?? [] {
            if let value = result.payloadStringValue, !payloads.contains(value) { payloads.append(value) }
        }
        if !payloads.isEmpty { return .codes(payloads) }

        // Order lines top-to-bottom, then left-to-right for lines on the same row.
        let lines: [(box: CGRect, string: String)] = (text.results ?? []).compactMap { obs in
            guard let s = obs.topCandidates(1).first?.string else { return nil }
            return (obs.boundingBox, s)
        }
        let sorted = lines.sorted { a, b in
            let sameRow = abs(a.box.midY - b.box.midY) < min(a.box.height, b.box.height) * 0.5
            return sameRow ? a.box.minX < b.box.minX : a.box.midY > b.box.midY
        }
        let joined = sorted.map(\.string).joined(separator: "\n")
        return joined.isEmpty ? .nothing : .text(joined)
    }

    @MainActor
    static func perform(on image: CGImage) async {
        let outcome = await Task.detached(priority: .userInitiated) { analyze(image) }.value
        let pb = NSPasteboard.general
        switch outcome {
        case .codes(let payloads):
            let value = payloads.joined(separator: "\n")
            pb.clearContents()
            pb.setString(value, forType: .string)
            let isLink = payloads.count == 1 && URL(string: value)?.scheme?.hasPrefix("http") == true
            HUD.show(isLink ? "QR code link copied" : "QR code copied", detail: value, symbol: "qrcode")
        case .text(let string):
            pb.clearContents()
            pb.setString(string, forType: .string)
            let count = string.split(separator: "\n").count
            HUD.show(count == 1 ? String(localized: "Text copied (1 line)") : String(localized: "Text copied (\(count) lines)"), detail: string.replacingOccurrences(of: "\n", with: " "),
                     symbol: "text.viewfinder")
        case .nothing:
            HUD.warn(String(localized: "No text or QR code found"))
        }
    }
}
