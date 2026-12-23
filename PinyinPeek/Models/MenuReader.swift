import CoreGraphics
import Foundation

/// Menu mode's reading: the sentence splitter's output, pruned to the menu board.
///
/// A menu photo is a board among other things — a stall sign, a QR code, the
/// street behind it — and the recogniser reads all of it, so a whole-image read
/// of a stall turns the sign into sentences. The board is where the prices are:
/// the union of the price-carrying lines, padded by one line height, is the
/// menu, and a sentence that lives outside it is the stall, not the menu. Fewer
/// than three price lines and there is no board to speak of: the reading comes
/// back unpruned, and the button then behaves like whole image.
enum MenuReader {

    /// The section headings of a menu, translated natively. The engine reads 包点
    /// as "packet point", and a menu's section names are a small closed set that
    /// does not need an engine at all. Anything not here goes to the engine.
    private static let headings: [String: String] = [
        "包点": "buns & dim sum",
        "点心": "dim sum",
        "饮品": "drinks",
        "饮料": "drinks",
        "酒水": "drinks",
        "特色": "specialties",
        "招牌": "signature dishes",
        "凉菜": "cold dishes",
        "热菜": "hot dishes",
        "主食": "staples",
        "小吃": "snacks",
        "小食": "snacks",
        "汤类": "soups",
        "汤": "soup",
        "甜品": "desserts",
        "早餐": "breakfast",
        "午餐": "lunch",
        "晚餐": "dinner",
        "菜单": "menu",
        "价目表": "price list",
    ]

    /// The dictionary translation of `text` as a menu section heading, or nil.
    static func headingTranslation(_ text: String) -> String? {
        headings[text.trimmingCharacters(in: .whitespaces)]
    }

    /// The sentences of a menu-mode reading: `SentenceSplitter.split`'s output —
    /// so a menu row is already cut at its prices — pruned to the board. The
    /// region is the union of the price-carrying lines padded by the tallest
    /// one's height; a sentence lives inside it when its centre does.
    static func read(_ lines: [OcrLine]) -> [Sentence] {
        let all = SentenceSplitter.split(lines)
        let priceLines = lines.filter { SentenceSplitter.hasPrice($0.text) }
        guard priceLines.count >= 3 else { return all }
        var left = CGFloat.greatestFiniteMagnitude
        var top = CGFloat.greatestFiniteMagnitude
        var right = -CGFloat.greatestFiniteMagnitude
        var bottom = -CGFloat.greatestFiniteMagnitude
        var pad: CGFloat = 0
        for line in priceLines {
            let box = lineBox(line)
            left = min(left, box.minX); top = min(top, box.minY)
            right = max(right, box.maxX); bottom = max(bottom, box.maxY)
            pad = max(pad, box.height)
        }
        left -= pad; top -= pad; right += pad; bottom += pad
        return all.filter { s in
            let cx = (s.box.minX + s.box.maxX) / 2
            let cy = (s.box.minY + s.box.maxY) / 2
            return cx >= left && cx <= right && cy >= top && cy <= bottom
        }
    }

    /// The union of a line's character boxes.
    private static func lineBox(_ line: OcrLine) -> CGRect {
        guard let first = line.chars.first?.box else { return .zero }
        var box = first
        for ch in line.chars.dropFirst() { box = box.union(ch.box) }
        return box
    }
}