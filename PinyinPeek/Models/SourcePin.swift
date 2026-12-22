import Foundation

/// What the pinned reading is made of.
enum SourceScript {
    case han
    case other
}

/// The two decisions a read gets exactly once: what the text is made of, and
/// which way it runs.
///
/// Ported from skomae/pinyin-peek's `camera/SourcePin.kt`. Both are read from
/// the first reading and then held for as long as that read stands: a later
/// pass that reads mostly digits, or that loses the columns of a vertical
/// page, would otherwise conclude "this is Latin now" and switch engines
/// mid-read — pinyin disappearing, glosses jumping, the whole overlay
/// re-laying out between two looks at the same page. The user's next read is
/// the only thing that recomputes them.
final class SourcePin {

    private(set) var script: SourceScript = .han

    /// Whether the text runs down the page rather than across it.
    private(set) var vertical = false

    private(set) var isPinned = false

    /// Whether the pinned text is worth handing to the Chinese→English engine.
    var translates: Bool { script == .han }

    /// A fifteenth of the characters being Han is enough. A reading of Chinese
    /// picks up digits, punctuation and the odd Latin letter, and a page of
    /// English picked up from the edge of a Chinese sign shouldn't qualify.
    static let hanFloor: Float = 0.15

    /// Takes the first reading. Returns true if this call pinned it; every
    /// later call for the same read does nothing.
    ///
    /// `lineDirections` is one entry per recognised line: true for top to
    /// bottom, false for across, nil for a line too short to have a direction.
    @discardableResult
    func pin(text: String, lineDirections: [Bool?]) -> Bool {
        guard !isPinned else { return false }
        script = SourcePin.hanShare(text) >= SourcePin.hanFloor ? .han : .other
        vertical = lineDirections.count(where: { $0 == true }) > lineDirections.count(where: { $0 == false })
        isPinned = true
        return true
    }

    func clear() {
        script = .han
        vertical = false
        isPinned = false
    }

    /// The share of `text`'s visible characters that are Han ideographs.
    static func hanShare(_ text: String) -> Float {
        var visible = 0
        var han = 0
        for c in text {
            if c.isWhitespace { continue }
            visible += 1
            if isHan(c) { han += 1 }
        }
        guard visible > 0 else { return 0 }
        return Float(han) / Float(visible)
    }

    static func isHan(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }
}