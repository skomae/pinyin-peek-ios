import Vision
import CoreGraphics
import Foundation

/// On-device Chinese text recognition via the Vision framework.
///
/// Ported from skomae/pinyin-peek's `ocr/MlKitOcr.kt`: the same reading order
/// for vertical columns, the same even-split fallback when the recogniser does
/// not hand back per-character boxes, the same confidence floor for quick
/// looks. Vision replaces ML Kit the way `NLTokenizer` replaces HanLP on the
/// iOS side of VoicePad: the platform-native engine, no vendor SDK, no network.
enum VisionOcrError: Error {
    case recognitionFailed(String)
}

struct VisionOcr {

    /// Recognises Chinese text in `image`, with per-character boxes in image
    /// points (top-left origin, like UIKit).
    ///
    /// `minConfidence` drops lines the recogniser was not sure of, for the
    /// quick looks taken while the user waits. A line with no confidence
    /// reported is always kept: dropping on a missing value would empty the
    /// screen.
    static func recognize(image: CGImage, minConfidence: Float = 0) async throws -> OcrResult {
        // The continuation only carries the raw observations; everything the
        // solver would otherwise have to infer inside it happens out here.
        let observations: [VNRecognizedTextObservation] = try await withCheckedThrowingContinuation { continuation in
            let request = VNRecognizeTextRequest { req, error in
                if let error {
                    continuation.resume(throwing: VisionOcrError.recognitionFailed(error.localizedDescription))
                    return
                }
                // The request's results arrive typed through the base request
                // class; cast them back to the text observations.
                let results = (req.results as? [VNRecognizedTextObservation]) ?? []
                continuation.resume(returning: results)
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "zh-Hant"]
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                continuation.resume(throwing: error)
            }
        }
        let size = CGSize(width: image.width, height: image.height)
        let candidates: [(line: OcrLine, confidence: Float)] = observations.compactMap { line(from: $0, size: size) }
        let kept = minConfidence <= 0
            ? candidates
            : candidates.filter { $0.confidence <= 0 || $0.confidence >= minConfidence }
        let lines = inReadingOrder(kept.map { $0.line })
        let confidence = kept.isEmpty
            ? 0
            : kept.map { $0.confidence }.reduce(0,+) / Float(kept.count)
        return OcrResult(lines: lines, confidence: confidence)
    }

    /// One recognised line with per-character boxes, or nil when the line is
    /// empty. Character boxes come from the candidate's per-range bounding
    /// boxes; when Vision gives none, the line box is divided evenly along its
    /// long axis, the way the Android recogniser's fallback does.
    private static func line(from observation: VNRecognizedTextObservation, size: CGSize) -> (line: OcrLine, confidence: Float)? {
        guard let candidate = observation.topCandidates(1).first else { return nil }
        let text = candidate.string
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        var chars: [OcrChar] = []
        var missingBoxes = false
        // Per-character boxes, one range per character. Whitespace is skipped,
        // the way the Android recogniser filters it out.
        var previous = text.startIndex
        for ch in text {
            let next = text.index(after: previous)
            if ch.isWhitespace {
                previous = next
                continue
            }
            if let box = characterBox(candidate, previous..<next) {
                chars.append(OcrChar(char: ch, box: denormalized(box, size)))
            } else {
                missingBoxes = true
            }
            previous = next
        }
        // A character with no box of its own would desynchronise the text from
        // the boxes, so one missing sends the whole line to the even split —
        // the same all-or-nothing rule the Android fallback uses per element.
        if missingBoxes || chars.isEmpty {
            chars = splitEvenly(text, box: denormalized(observation.boundingBox, size))
        }
        guard !chars.isEmpty else { return nil }
        return (OcrLine(chars: chars), candidate.confidence)
    }

    /// The recogniser's box for one character range, in normalized image
    /// coordinates, or nil when it gives none.
    private static func characterBox(_ candidate: VNRecognizedText, _ range: Range<String.Index>) -> CGRect? {
        guard let observation = try? candidate.boundingBox(for: range) else { return nil }
        return observation.boundingBox
    }

    private static func denormalized(_ box: CGRect, _ size: CGSize) -> CGRect {
        CGRect(x: box.minX * size.width,
               y: (1 - box.maxY) * size.height,
               width: box.width * size.width,
               height: box.height * size.height)
    }

    /// Divides `box` into equal cells along its long axis, one per character.
    static func splitEvenlyForTesting(_ text: String, box: CGRect) -> [OcrChar] {
        splitEvenly(text, box: box)
    }

    private static func splitEvenly(_ text: String, box: CGRect) -> [OcrChar] {
        let cs = Array(text.filter { !$0.isWhitespace })
        guard !cs.isEmpty else { return [] }
        let vertical = box.height > box.width * 1.5 && cs.count > 1
        return cs.enumerated().map { i, c in
            if vertical {
                let step = box.height / CGFloat(cs.count)
                return OcrChar(char: c, box: CGRect(x: box.minX, y: box.minY + CGFloat(i) * step,
                                                    width: box.width, height: step))
            }
            let step = box.width / CGFloat(cs.count)
            return OcrChar(char: c, box: CGRect(x: box.minX + CGFloat(i) * step, y: box.minY,
                                                width: step, height: box.height))
        }
    }

    /// Vertical text reads in columns from right to left; Vision returns them
    /// left to right, exactly as ML Kit did. A column may come back in several
    /// pieces, so group by x before ordering by y.
    private static func inReadingOrder(_ lines: [OcrLine]) -> [OcrLine] {
        let verticalCount = lines.count { $0.vertical == true }
        let horizontalCount = lines.count { $0.vertical == false }
        if verticalCount <= horizontalCount { return lines }
        let widths = lines.flatMap { $0.chars.map { $0.box.width } }.sorted()
        guard !widths.isEmpty else { return lines }
        let charWidth = widths[widths.count / 2]
        func x(_ line: OcrLine) -> CGFloat {
            guard !line.chars.isEmpty else { return 0 }
            return line.chars.map { $0.box.midX }.reduce(0,+) / CGFloat(line.chars.count)
        }
        var columns: [[OcrLine]] = []
        for line in lines.sorted(by: { x($0) > x($1) }) {
            if var last = columns.last, let lastLine = last.last, x(lastLine) - x(line) < charWidth * 0.6 {
                last.append(line)
                columns[columns.count - 1] = last
            } else {
                columns.append([line])
            }
        }
        return columns.flatMap { column in
            column.sorted { ($0.chars.first?.box.minY ?? 0) < ($1.chars.first?.box.minY ?? 0) }
        }
    }
}