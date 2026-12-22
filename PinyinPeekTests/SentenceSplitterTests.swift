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