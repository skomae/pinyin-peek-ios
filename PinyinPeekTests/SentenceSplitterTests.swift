import CoreGraphics
import XCTest

// The test target compiles the model sources directly (no host app), so the
// types are already in the test module — no import needed.

/// A horizontal line of `text`, one character cell per character, starting at
/// (`left`, `top`). Mirrors the Android test's helpers so every case means the
/// same thing on both platforms.
private func hline(_ text: String, _ left: CGFloat, _ top: CGFloat, charW: CGFloat = 40, charH: CGFloat = 44) -> OcrLine {
    OcrLine(chars: text.enumerated().map { i, c in
        OcrChar(char: c, box: CGRect(x: left + CGFloat(i) * charW, y: top, width: charW, height: charH))
    })
}

/// A vertical line of `text`, one character cell per character, starting at
/// (`left`, `top`).
private func vline(_ text: String, _ left: CGFloat, _ top: CGFloat, charW: CGFloat = 44, charH: CGFloat = 40) -> OcrLine {
    OcrLine(chars: text.enumerated().map { i, c in
        OcrChar(char: c, box: CGRect(x: left, y: top + CGFloat(i) * charH, width: charW, height: charH))
    })
}

/// The sentence splitter is pure geometry and string arithmetic, so these run
/// anywhere the model sources compile — the JVM-side twin of the Android
/// suite's cases, ported case for case with the same names.
final class SentenceSplitterTests: XCTestCase {

    func testSplitsOnFullStop() {
        let out = SentenceSplitter.split([hline("你好。世界。", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["你好。", "世界。"])
    }

    func testWrappedLineJoinsTheParagraph() {
        // The first line carries no terminator: it reads on into the second.
        let out = SentenceSplitter.split([hline("今天天气很好", 0, 0), hline("我们去看电影。", 0, 44)])
        XCTAssertEqual(out.map(\.text), ["今天天气很好我们去看电影。"])
    }

    func testParagraphGapSplitsWithoutPunctuation() {
        let out = SentenceSplitter.split([hline("第一段没有标点", 0, 0), hline("第二段隔了一行", 0, 200)])
        XCTAssertEqual(out.map(\.text), ["第一段没有标点", "第二段隔了一行"])
    }

    func testClosingQuoteStaysWithItsSentence() {
        let out = SentenceSplitter.split([hline("太好了！”", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["太好了！”"])
    }

    func testEllipsisRunEndsOneSentence() {
        let out = SentenceSplitter.split([hline("等一下……好吧。", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["等一下……", "好吧。"])
    }

    func testRemainderWithoutTerminatorIsASentence() {
        let out = SentenceSplitter.split([hline("你好。还没说完", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["你好。", "还没说完"])
    }

    func testVerticalColumnsAreSeparateFlowsInOrder() {
        let out = SentenceSplitter.split([vline("第一列。", 100, 0), vline("第二列！", 50, 0)])
        // Input order is reading order: the recogniser already ordered the columns.
        XCTAssertEqual(out.map(\.text), ["第一列。", "第二列！"])
    }

    func testPunctuationAloneIsDropped() {
        let out = SentenceSplitter.split([hline("。。。，、", 0, 0)])
        XCTAssertTrue(out.isEmpty)
    }

    func testBarePriceIsDropped() {
        let out = SentenceSplitter.split([hline("2元", 0, 0)])
        XCTAssertTrue(out.isEmpty)
    }

    func testPriceWithCounterAndSeparatorIsDropped() {
        let out = SentenceSplitter.split([hline("5元/3个", 0, 0)])
        XCTAssertTrue(out.isEmpty)
    }

    func testItemWithItsPriceOnOneLineStays() {
        let out = SentenceSplitter.split([hline("糯米鸡4元", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["糯米鸡4元"])
    }

    func testMenuRowKeepsTheItemAndDropsThePricesLine() {
        // A board read as two lines per row: the item stays, the price goes.
        let out = SentenceSplitter.split([hline("香酥油条", 0, 0), hline("2元", 600, 0)])
        XCTAssertEqual(out.map(\.text), ["香酥油条"])
    }

    func testQuantityWithoutADigitIsContent() {
        let out = SentenceSplitter.split([hline("半份", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["半份"])
    }

    func testMenuRowSplitsAtEveryPrice() {
        // A row carrying several items becomes one sentence per item, not a run-on.
        let out = SentenceSplitter.split([hline("纯肉包 3元 粉条鲜肉包 2元 酸菜鲜肉包 2元", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["纯肉包 3元", "粉条鲜肉包 2元", "酸菜鲜肉包 2元"])
    }

    func testDecimalPricesSplitAtTheBoundary() {
        let out = SentenceSplitter.split([hline("白菜素包 1.5元 叉烧包 2.5元", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["白菜素包 1.5元", "叉烧包 2.5元"])
    }

    func testQuantityPriceWithSeparatorStaysInItsItem() {
        let out = SentenceSplitter.split([hline("香脆藕夹 5元/3个 汉口油香 2元", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["香脆藕夹 5元/3个", "汉口油香 2元"])
    }

    func testRowStartingWithAPriceStillSplits() {
        // The recogniser dropped the first item's name, so the row starts with its
        // price. The remaining slots carry the words: still a menu row, and the
        // bare "3元" fragment is dropped as a price.
        let out = SentenceSplitter.split([hline("3元 粉条鲜肉包 2元 酸菜鲜肉包 2元", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["粉条鲜肉包 2元", "酸菜鲜肉包 2元"])
    }

    func testProseWithTwoPricesStaysWhole() {
        // Two prices, but the slots are not menu items — the row is prose.
        let out = SentenceSplitter.split([hline("从3元涨到5元", 0, 0)])
        XCTAssertEqual(out.map(\.text), ["从3元涨到5元"])
    }

    func testPricePairIsNotAMenu() {
        let out = SentenceSplitter.split([hline("3元 5元", 0, 0)])
        XCTAssertTrue(out.isEmpty)
    }

    func testMenuRowSitsAmongProseLines() {
        // The prose around a menu row keeps its own sentences; the row splits at prices.
        let out = SentenceSplitter.split([
            hline("今天天气很好", 0, 0),
            hline("纯肉包 3元 粉条鲜肉包 2元", 0, 44),
            hline("我们去看电影。", 0, 88),
        ])
        XCTAssertEqual(out.map(\.text), ["今天天气很好", "纯肉包 3元", "粉条鲜肉包 2元", "我们去看电影。"])
    }

    func testMenuFragmentsDoNotOverlapAndCoverTheRow() {
        let out = SentenceSplitter.split([hline("纯肉包 3元 粉条鲜肉包 2元", 0, 0)])
        XCTAssertEqual(out.count, 2)
        // Each fragment covers exactly its own characters: six wide, then nine.
        XCTAssertEqual(out[0].box.maxX, 240, accuracy: 0.001)  // "纯肉包 3元" = six characters
        XCTAssertEqual(out[1].box.maxX, 600, accuracy: 0.001)  // the row ends at fifteen characters
        XCTAssertLessThan(out[0].box.minX, out[1].box.minX)
    }

    func testSentenceBoxIsTheUnionOfItsCharacters() {
        let out = SentenceSplitter.split([hline("今天天气很好", 0, 0), hline("我们去看电影。", 0, 44)])
        let box = out.single().box
        XCTAssertEqual(box.minX, 0, accuracy: 0.001)
        XCTAssertEqual(box.minY, 0, accuracy: 0.001)
        XCTAssertEqual(box.maxX, 280, accuracy: 0.001)  // the longer of the two lines: seven characters
        XCTAssertEqual(box.maxY, 88, accuracy: 0.001)   // both lines
    }
}

private extension Array {
    func single() -> Element {
        XCTAssertEqual(count, 1)
        return self[0]
    }
}