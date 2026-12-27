import CoreGraphics
import Foundation

/// One sentence of a reading: its text, and the box covering its characters.
struct Sentence {
    let text: String
    let box: CGRect
}

/// Finds the sentences in an OCR reading, so each can be translated on its own.
///
/// Ported from skomae/pinyin-peek's `ocr/SentenceSplitter.kt`, case for case,
/// including the rule that drops bare prices: a menu board reads as item lines
/// and price lines side by side, and "2元" on its own is not worth a translation
/// — everyone knows what it says.
///
/// Chinese has no spaces, and the recogniser breaks a paragraph wherever the
/// photo runs out, so line boundaries are not sentence boundaries: a sentence
/// usually spans several lines, and a page holds several sentences. Handing the
/// engine the whole reading glued together gives it a wall of text and a run-on
/// translation; giving it one sentence at a time gives it something it can
/// actually translate. The boundaries are found natively: by punctuation where
/// the text carries any, and by layout where it does not — lines of similar
/// height, close together and aligned left read on from each other.
enum SentenceSplitter {

    /// Full stop, question mark, exclamation mark, ellipsis and semicolon end a sentence.
    private static let terminators: Set<Character> = ["。", "！", "？", "…", "；"]

    /// Closing quotes and brackets belong to the sentence they close.
    private static let closers: Set<Character> = ["」", "』", "）", ")", "】", "》", "〉", "”", "’", "»"]

    /// Units and counters a price line is allowed to be made of.
    private static let priceUnits: Set<Character> = [
        "元", "块", "钱", "角", "分", "个", "份", "只", "杯", "碗", "瓶", "盒", "包",
        "斤", "两", "克", "毫", "升", "串", "支", "张", "件", "千", "百", "万",
    ]

    /// Separators a price line is allowed to be made of.
    private static let priceMarks: Set<Character> = [".", ",", "/", "／", "-", "~", "～", "¥", "￥", "$", "€"]

    /// The sentences of `lines`, in reading order. Vertical columns are read one
    /// at a time and each is its own flow; horizontal lines group into paragraphs
    /// by layout first. Vertical flows come first, matching the order the
    /// Android app draws them.
    static func split(_ lines: [OcrLine]) -> [Sentence] {
        var out: [Sentence] = []
        for line in lines where isVertical(line) { out += splitChars(line.chars) }
        let horizontal = lines.filter { !isVertical($0) }.sorted { $0.box.minY < $1.box.minY }
        var pending: [OcrLine] = []
        for line in horizontal {
            guard let ends = menuSplitEnds(line.text) else {
                pending.append(line)
                continue
            }
            // A menu row stands apart: flush the prose around it, then cut at the prices.
            for block in groupBlocks(pending) { out += splitChars(block) }
            pending.removeAll()
            out += menuSentences(line.chars, ends)
        }
        for block in groupBlocks(pending) { out += splitChars(block) }
        // Punctuation alone is not worth translating, and neither is a bare price.
        // A sentence is kept when it carries Han or ASCII letters or digits and
        // is not nothing but a price or a quantity.
        return out.filter { !isPriceOnly($0.text) && $0.text.contains(where: hasContent) }
    }

    private static func hasContent(_ c: Character) -> Bool {
        if isHan(c) { return true }
        // ASCII letters or digits, the Kotlin side's `isLetterOrDigit() && code < 128`.
        guard c.isASCII, let scalar = c.unicodeScalars.first else { return false }
        let v = scalar.value
        return (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v) || (0x30...0x39).contains(v)
    }

    /// Whether `line` runs top to bottom.
    private static func isVertical(_ line: OcrLine) -> Bool {
        guard line.chars.count >= 2, let first = line.chars.first, let last = line.chars.last else { return false }
        let dy = abs((last.box.midY - first.box.midY))
        let dx = abs((last.box.midX - first.box.midX))
        return dy > dx
    }

    private static func isHan(_ c: Character) -> Bool {
        guard let scalar = c.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }

    /// One paragraph: the characters of its lines, in reading order.
    ///
    /// A line joins the last block whose characters are of comparable height,
    /// whose gap from it is one line or less, and whose left edge it shares: a
    /// wrapped paragraph is one block and two paragraphs never merge.
    private static func groupBlocks(_ lines: [OcrLine]) -> [[OcrChar]] {
        var blocks: [(chars: [OcrChar], lineHeight: CGFloat, box: CGRect)] = []
        for line in lines {
            let box = line.box
            let h = box.height
            var joined = false
            for i in blocks.indices.reversed() {
                let b = blocks[i]
                let ratio = max(b.lineHeight, h) / min(b.lineHeight, h)
                let gap = box.minY - b.box.maxY
                if ratio < 1.35, (-0.5 * h)...(0.8 * h) ~= gap, abs(box.minX - b.box.minX) < 2.5 * h {
                    blocks[i].chars += line.chars
                    blocks[i].box = b.box.union(box)
                    joined = true
                    break
                }
            }
            if !joined { blocks.append((chars: line.chars, lineHeight: h, box: box)) }
        }
        return blocks.map { $0.chars }
    }

    /// Splits one flow's characters into sentences. A sentence ends at a
    /// terminator plus any run of further terminators and closing quotes or
    /// brackets after it; a flow that ends without one still yields its
    /// remainder, because a photo can cut a sentence off mid-air.
    private static func splitChars(_ chars: [OcrChar]) -> [Sentence] {
        guard !chars.isEmpty else { return [] }
        let text = Array(chars.map { $0.char })
        var out: [Sentence] = []
        var start = 0
        var i = 0
        while i < text.count {
            guard terminators.contains(text[i]) else { i += 1; continue }
            var end = i
            while end + 1 < text.count {
                let next = text[end + 1]
                if terminators.contains(next) || closers.contains(next) { end += 1 } else { break }
            }
            out += sentence(chars, start, end + 1)
            start = end + 1
            // Skip the whole run just consumed; a terminator inside it ended
            // this sentence, not the next one.
            i = end + 1
        }
        if start < text.count { out += sentence(chars, start, text.count) }
        return out
    }

    /// The sentence covering characters `start` until `end`, with the union of their boxes.
    private static func sentence(_ chars: [OcrChar], _ from: Int, _ to: Int) -> [Sentence] {
        let part = Array(chars[from..<to])
        var box = part[0].box
        for c in part.dropFirst() { box = box.union(c.box) }
        return [Sentence(text: String(part.map { $0.char }), box: box)]
    }

    /// Whether `text` is nothing but a price or a quantity — "2元", "5元/3个",
    /// "¥12" — which no one needs translated. A real line carries a word
    /// somewhere: "糯米鸡4元" is an item with its price on it, and stays.
    private static func isPriceOnly(_ text: String) -> Bool {
        var hasDigit = false
        for c in text {
            if isDigitChar(c) { hasDigit = true }
            else if priceUnits.contains(c) || priceMarks.contains(c) || c.isWhitespace { continue }
            else { return false }
        }
        return hasDigit
    }

    /// ASCII and fullwidth decimal digits — the shapes a price line carries.
    private static func isDigitChar(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x30...0x39).contains(v) || (0xFF10...0xFF19).contains(v)
    }

    private static func isPriceDigit(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x30...0x39).contains(v) || (0xFF10...0xFF19).contains(v)
    }

    private static func isAsciiLetter(_ c: Character) -> Bool {
        guard c.isASCII, let v = c.unicodeScalars.first?.value else { return false }
        return (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
    }

    /// The price tokens in `text` as (start, end) pairs — "3元", "1.5元",
    /// "5元/3个". MenuReader asks whether a line carries any price to find the
    /// board, and this is the one scanner both of them use.
    static func priceTokens(_ text: String) -> [(start: Int, end: Int)] {
        let chars = Array(text)
        var tokens: [(start: Int, end: Int)] = []
        var i = 0
        while i < chars.count {
            if !isPriceDigit(chars[i]) { i += 1; continue }
            let start = i
            var j = i
            while j < chars.count && isPriceDigit(chars[j]) { j += 1 }
            if j + 1 < chars.count && (chars[j] == "." || chars[j] == "．") && isPriceDigit(chars[j + 1]) {
                j += 2
                while j < chars.count && isPriceDigit(chars[j]) { j += 1 }
            }
            if j >= chars.count || !priceUnits.contains(chars[j]) { i = j; continue }
            j += 1 // the unit
            // One trailing quantity — "5元/3个", "10元3份": a mark, digits, a unit.
            var q = j
            if q < chars.count && priceMarks.contains(chars[q]) { q += 1 }
            let digits = q
            while q < chars.count && isPriceDigit(chars[q]) { q += 1 }
            if q > digits && q < chars.count && priceUnits.contains(chars[q]) { q += 1 }
            j = q
            tokens.append((start, j))
            i = j
        }
        return tokens
    }

    /// Whether `text` carries at least one price token.
    static func hasPrice(_ text: String) -> Bool { !priceTokens(text).isEmpty }

    /// The end offsets of every price token in `text`, or nil when the line is not
    /// a menu row: fewer than two tokens, or an item slot without two letters of
    /// its own. "从3元涨到5元" is prose carrying two prices and stays whole;
    /// "3元 5元" is a price pair the bare-price filter drops.
    private static func menuSplitEnds(_ text: String) -> [Int]? {
        let chars = Array(text)
        let tokens = priceTokens(text)
        guard tokens.count >= 2 else { return nil }
        // Every item slot must carry a word of its own: the text before each token,
        // two or more Han or ASCII letters. A slot of only digits or units means the
        // tokens are not item prices.
        var prevEnd = 0
        for (idx, token) in tokens.enumerated() {
            let slot = Array(chars[prevEnd..<token.start])
            let words = slot.count(where: { isHan($0) || isAsciiLetter($0) })
            if words < 2 {
                // The first slot may be empty: the recogniser sometimes drops the
                // first item's name and the row starts with its price ("3元 粉条
                // 鲜肉包 2元 …"). Any other short slot means the tokens are not
                // item prices — "从3元涨到5元" carries one letter before its first.
                if idx == 0 && words == 0 { prevEnd = token.end; continue }
                return nil
            }
            prevEnd = token.end
        }
        return tokens.map { $0.end }
    }

    /// The sentences of one menu row, cut at its price tokens; the tail after the
    /// last price is one too.
    private static func menuSentences(_ chars: [OcrChar], _ ends: [Int]) -> [Sentence] {
        var out: [Sentence] = []
        var start = 0
        for end in ends {
            if start < end {
                let s = sentence(chars, start, end)[0]
                out.append(Sentence(text: s.text.trimmingCharacters(in: .whitespaces), box: s.box))
            }
            start = end
        }
        if start < chars.count {
            let s = sentence(chars, start, chars.count)[0]
            out.append(Sentence(text: s.text.trimmingCharacters(in: .whitespaces), box: s.box))
        }
        return out
    }
}