import CoreGraphics
import Vision

/// A line of text found by Vision, with per-word boxes (image pixels, top-left origin).
struct RecognizedTextLine {
    let rect: CGRect
    let words: [CGRect]
    let string: String
}

enum TextRecognizer {
    static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        return request
    }

    static func recognizeLines(in image: CGImage) -> [RecognizedTextLine] {
        let request = makeRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do { try handler.perform([request]) } catch { return [] }

        let w = CGFloat(image.width), h = CGFloat(image.height)
        func convert(_ box: CGRect) -> CGRect {
            CGRect(x: box.minX * w, y: (1 - box.maxY) * h, width: box.width * w, height: box.height * h)
        }

        var lines: [RecognizedTextLine] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let lineRect = convert(observation.boundingBox)
            let text = candidate.string
            var words: [CGRect] = []
            text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .byWords) { _, range, _, _ in
                if let box = try? candidate.boundingBox(for: range) {
                    let r = convert(box.boundingBox)
                    // Keep the word's horizontal extent but the line's vertical extent → perfectly straight.
                    words.append(CGRect(x: r.minX, y: lineRect.minY, width: r.width, height: lineRect.height))
                }
            }
            if words.isEmpty { words = [lineRect] }
            lines.append(RecognizedTextLine(rect: lineRect, words: words.sorted { $0.minX < $1.minX }, string: text))
        }
        return lines.sorted { $0.rect.minY < $1.rect.minY }
    }
}
