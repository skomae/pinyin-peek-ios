import CoreGraphics
import Foundation

/// One recognised character with its box in image points.
struct OcrChar {
    let char: Character
    let box: CGRect
}

/// One recognised line of text, character by character.
struct OcrLine {
    let chars: [OcrChar]

    var text: String { String(chars.map { $0.char }) }

    /// The union of the character boxes.
    var box: CGRect {
        guard let first = chars.first else { return .null }
        return chars.dropFirst().reduce(first.box) { $0.union($1.box) }
    }

    /// Whether the line runs top to bottom; nil for a single character.
    var vertical: Bool? {
        guard chars.count >= 2, let first = chars.first, let last = chars.last else { return nil }
        return abs(last.box.midY - first.box.midY) > abs(last.box.midX - first.box.midX)
    }
}

/// Result of an OCR pass.
struct OcrResult {
    let lines: [OcrLine]
    /// How sure the recogniser was, 0 to 1.
    let confidence: Float

    /// All lines joined with no separator (Chinese has no spaces).
    var text: String { lines.map { $0.text }.joined() }

    static let empty = OcrResult(lines: [], confidence: 0)
}