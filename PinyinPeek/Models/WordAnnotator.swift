import CoreGraphics
import Foundation

/// One character of an annotated word, with its box in image points.
struct AnnotatedChar {
    let char: Character
    let pinyin: String
    let box: CGRect
}

/// A segmented word: its characters (each with pinyin), a short gloss, and
/// every dictionary reading for the tap panel.
struct AnnotatedWord {
    let text: String
    let chars: [AnnotatedChar]
    /// Short gloss drawn beside the word, e.g. "to learn".
    let gloss: String
    /// Every dictionary reading, best match first, shown when the word is tapped.
    let readings: [Reading]
    /// True when the line runs top to bottom.
    let vertical: Bool

    struct Reading {
        let pinyin: String
        let english: String
    }

    /// The union of the character boxes.
    var box: CGRect {
        guard let first = chars.first else { return .null }
        return chars.dropFirst().reduce(first.box) { $0.union($1.box) }
    }

    /// The word's pinyin line, syllables joined with spaces.
    var pinyin: String {
        chars.map(\.pinyin).filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Turns OCR lines into words with per-character pinyin and a per-word gloss,
/// so both can be drawn directly over the source characters.
///
/// Ported from skomae/pinyin-peek's `translation/WordAnnotator.kt`, with the
/// HanLP segmentation and dictionary swapped for voicepad-apple's proven iOS
/// stack: `NLTokenizer` cuts the words, the bundled CC-CEDICT dictionary
/// (`zh_dict.dat`) answers meanings, and ICU's Han–Latin transform reads the
/// hanzi. Words never span lines.
struct WordAnnotator {

    let breakdown: WordBreakdown

    /// Annotates every line. `dx`/`dy` shift OCR boxes (relative to a cropped
    /// image) back into full-image coordinates. `vertical` is the direction
    /// pinned for the whole read; when given it wins for every line, so a
    /// reading that lands mostly digits cannot turn a column of text into rows
    /// halfway through a read.
    func annotate(lines: [OcrLine], dx: CGFloat = 0, dy: CGFloat = 0, vertical: Bool? = nil) -> [AnnotatedWord] {
        let verticalCount = lines.count { $0.vertical == true }
        let horizontalCount = lines.count { $0.vertical == false }
        let majorityVertical = verticalCount > horizontalCount
        return lines.flatMap { line in
            // Without a pin, a one-character line follows the rest of the read.
            let runsDown = vertical ?? line.vertical ?? majorityVertical
            return annotateLine(line, dx: dx, dy: dy, vertical: runsDown)
        }
    }

    private func annotateLine(_ line: OcrLine, dx: CGFloat, dy: CGFloat, vertical: Bool) -> [AnnotatedWord] {
        let result = breakdown.analyse(line.text)
        let chars = Array(line.chars)
        return result.cards.compactMap { card in
            guard card.start >= 0, card.end <= chars.count, card.end > card.start else { return nil }
            let wordChars = Array(chars[card.start..<card.end])
            let pinyins = perCharPinyin(card)
            let annotated = wordChars.enumerated().map { i, oc in
                AnnotatedChar(char: oc.char,
                              pinyin: pinyins.indices.contains(i) ? pinyins[i] : "",
                              box: oc.box.offsetBy(dx: dx, dy: dy))
            }
            let gloss = WordAnnotator.shortGloss(card.best?.gloss ?? "")
            let readings = card.senses.map { AnnotatedWord.Reading(pinyin: $0.pinyin, english: $0.gloss) }
            return AnnotatedWord(text: card.text, chars: annotated, gloss: gloss,
                                 readings: readings, vertical: vertical)
        }
    }

    /// One pinyin syllable per character of the word. The dictionary's reading
    /// for the whole word wins when its syllables line up with the characters;
    /// per-character readings fill in the rest, so unpronounceable or unknown
    /// text simply carries no pinyin rather than a wrong one.
    private func perCharPinyin(_ card: WordBreakdown.Card) -> [String] {
        let wordChars = Array(card.text)
        let syllables = (card.pinyin ?? "").split(separator: " ").map(String.init)
        if syllables.count == wordChars.count, !wordChars.isEmpty { return syllables }
        if card.characters.count == wordChars.count, card.characters.contains(where: { !($0.pinyin ?? "").isEmpty }) {
            return card.characters.map { $0.pinyin ?? "" }
        }
        return wordChars.map { ChineseSegmenter.usualReading(String($0)) ?? "" }
    }

    /// Prefixes that mark a dictionary sense as a remark rather than a meaning.
    static let skipPrefixes = ["surname ", "variant of", "old variant", "used in ", "Japanese variant", "abbr. for"]

    /// First sense of a CC-CEDICT definition, e.g.
    /// "(bound form) to walk; to go, …" → "to walk". Ported from Android's
    /// `WordAnnotator.shortGloss` so both apps gloss a word the same way.
    static func shortGloss(_ english: String) -> String {
        var senses: [String] = []
        var current = ""
        var depth = 0
        for c in english {
            switch c {
            case "(", "[": depth += 1
            case ")", "]": depth = max(depth - 1, 0)
            default: break
            }
            if depth == 0, c == ";" || c == "," {
                senses.append(current)
                current = ""
            } else {
                current.append(c)
            }
        }
        senses.append(current)
        for raw in senses {
            var s = raw.trimmingCharacters(in: .whitespaces)
            // Drop leading qualifiers like "(bound form)".
            while s.hasPrefix("(") {
                guard let close = s.firstIndex(of: ")") else { break }
                if s.index(after: close) == s.endIndex { break }
                s = String(s[s.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            }
            s = s.replacing(#"\S+\[[^\]]*\]"#, with: " ")
            s = s.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            // A sense that is only a remark says little; prefer a later one.
            if !s.isEmpty, !s.hasPrefix("("), !skipPrefixes.contains(where: { s.hasPrefix($0) }) { return s }
        }
        return senses.first?.trimmingCharacters(in: .whitespaces) ?? ""
    }
}