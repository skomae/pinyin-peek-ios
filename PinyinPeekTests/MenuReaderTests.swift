import CoreGraphics
import XCTest

// The test target compiles the model sources directly (no host app), so the
// types are already in the test module — no import needed.

/// A horizontal line of `text`, one character cell per character, starting at
/// (`left`, `top`). The splitter suite's helper is file-private to its file, so
/// this file carries its own twin — same cells, same meaning.
private func mline(_ text: String, _ left: CGFloat, _ top: CGFloat, charW: CGFloat = 40, charH: CGFloat = 44) -> OcrLine {
    OcrLine(chars: text.enumerated().map { i, c in
        OcrChar(char: c, box: CGRect(x: left + CGFloat(i) * charW, y: top, width: charW, height: charH))
    })
}

/// Menu mode's reading: the board is where the prices are, and the stall around
/// it is pruned. The twins of the Android suite's MenuReaderTest cases.
final class MenuReaderTests: XCTestCase {

    func testHeadingTranslationIsNativeAndTrimmed() {
        XCTAssertEqual(MenuReader.headingTranslation("包点"), "buns & dim sum")
        XCTAssertEqual(MenuReader.headingTranslation(" 饮品 "), "drinks")
        XCTAssertNil(MenuReader.headingTranslation("糯米鸡"))
        XCTAssertNil(MenuReader.headingTranslation("纯肉包 3元"))
    }

    func testTheBoardIsKeptAndTheStallIsPruned() {
        // A sign far above the board, a heading, three price rows, a note far below.
        let out = MenuReader.read([
            mline("Street food stall", 0, 0),
            mline("包点", 200, 360),
            mline("纯肉包 3元 粉条鲜肉包 2元", 100, 400),
            mline("茄子青椒包 2元 白菜素包 1.5元", 100, 444),
            mline("糯米鸡 4元 八宝粥 3元", 100, 488),
            mline("谢谢光临", 0, 1200),
        ])
        // The heading and every item — menu rows cut at their prices — and the
        // stall around the board, pruned away.
        XCTAssertEqual(out.map(\.text), ["包点", "纯肉包 3元", "粉条鲜肉包 2元", "茄子青椒包 2元",
                                         "白菜素包 1.5元", "糯米鸡 4元", "八宝粥 3元"])
    }

    func testTwoPriceLinesAreNotABoard() {
        // Fewer than three price lines: no board to prune to, nothing is dropped.
        let out = MenuReader.read([mline("糯米鸡 4元", 0, 0), mline("白粥 2元", 0, 1000)])
        XCTAssertEqual(out.map(\.text), ["糯米鸡 4元", "白粥 2元"])
    }

    func testAHeadingOneLineAboveTheBoardStays() {
        // The padding is one line height: a heading a line above the first price
        // row is on the board; anything further out is the stall.
        let out = MenuReader.read([
            mline("远", 0, 0),
            mline("包点", 0, 360),
            mline("纯肉包 3元 白粥 2元", 0, 404),
            mline("豆浆 3元 油条 2.5元", 0, 448),
            mline("茶叶蛋 1.5元", 0, 492),
        ])
        XCTAssertTrue(out.contains { $0.text == "包点" })
        XCTAssertFalse(out.contains { $0.text == "远" })
    }
}