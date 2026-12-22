import CoreGraphics
import XCTest

// Test-target sources are compiled into the test module directly.

private func hline(_ text: String, _ left: CGFloat = 0, _ top: CGFloat = 0, charW: CGFloat = 40, charH: CGFloat = 44) -> OcrLine {
    OcrLine(chars: text.enumerated().map { i, c in
        OcrChar(char: c, box: CGRect(x: left + CGFloat(i) * charW, y: top, width: charW, height: charH))
    })
}

final class SourcePinTests: XCTestCase {

    func testHanShareCountsVisibleCharactersOnly() {
        XCTAssertEqual(SourcePin.hanShare("你好"), 1.0, accuracy: 0.001)
        // Only whitespace is invisible: the full stop counts, so 2 of 6.
        XCTAssertEqual(SourcePin.hanShare("你好abc。"), 1.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(SourcePin.hanShare("   "), 0.0, accuracy: 0.001)
        XCTAssertEqual(SourcePin.hanShare("hello world"), 0.0, accuracy: 0.001)
    }

    func testPinOnceThenHeld() {
        let pin = SourcePin()
        XCTAssertTrue(pin.pin(text: "你好世界", lineDirections: [false, false]))
        // A later reading that looks like Latin must not flip the pin.
        XCTAssertFalse(pin.pin(text: "12345", lineDirections: [true]))
        XCTAssertTrue(pin.translates)
        XCTAssertFalse(pin.vertical)
    }

    func testEnglishPageDoesNotQualify() {
        let pin = SourcePin()
        pin.pin(text: "Please keep off the grass. Thank you.", lineDirections: [false, false])
        XCTAssertFalse(pin.translates)
    }

    func testVerticalWhenMostLinesRunDown() {
        let pin = SourcePin()
        pin.pin(text: "東風夜放花千樹", lineDirections: [true, true, false])
        XCTAssertTrue(pin.vertical)
        let other = SourcePin()
        other.pin(text: "横着的一行字", lineDirections: [false, true])
        XCTAssertFalse(other.vertical)
    }

    func testClearResets() {
        let pin = SourcePin()
        pin.pin(text: "你好", lineDirections: [true])
        pin.clear()
        XCTAssertFalse(pin.isPinned)
        XCTAssertTrue(pin.translates)
        XCTAssertFalse(pin.vertical)
    }
}

final class TranslationMemoryTests: XCTestCase {

    func testRoundTrip() {
        let memory = TranslationMemory()
        XCTAssertNil(memory.get("你好"))
        memory.put("你好", "hello")
        XCTAssertEqual(memory.get("你好"), "hello")
        XCTAssertEqual(memory.size, 1)
    }

    func testBlankIsIgnored() {
        let memory = TranslationMemory()
        memory.put("  ", "hello")
        memory.put("你好", "   ")
        XCTAssertEqual(memory.size, 0)
    }

    func testCapacityEvictsLeastRecentlyUsed() {
        let memory = TranslationMemory(capacity: 2)
        memory.put("a", "1")
        memory.put("b", "2")
        // Touching "a" makes "b" the eldest.
        XCTAssertEqual(memory.get("a"), "1")
        memory.put("c", "3")
        XCTAssertNil(memory.get("b"))
        XCTAssertEqual(memory.get("a"), "1")
        XCTAssertEqual(memory.get("c"), "3")
    }

    func testClear() {
        let memory = TranslationMemory()
        memory.put("a", "1")
        memory.clear()
        XCTAssertEqual(memory.size, 0)
    }
}

private final class StubTranslator: SentenceTranslator {
    var answers: [String: String] = [:]
    var failures: Set<String> = []
    var calls: [String] = []

    func translate(_ text: String) async throws -> String {
        calls.append(text)
        if failures.contains(text) { throw NSError(domain: "stub", code: 1) }
        return answers[text] ?? ""
    }
}

private func sentence(_ text: String) -> Sentence {
    Sentence(text: text, box: CGRect(x: 0, y: 0, width: 100, height: 20))
}

final class SentenceTranslationTests: XCTestCase {

    func testTranslatesInOrderAndPublishesEach() async throws {
        let translator = StubTranslator()
        translator.answers = ["一": "one", "二": "two", "三": "three"]
        let memory = TranslationMemory()
        var published: [(Int, String)] = []
        let out = try await SentenceTranslation.run(
            sentences: [sentence("一"), sentence("二"), sentence("三")],
            translator: translator, memory: memory,
            onProgress: { published.append(($0, $1)) })
        XCTAssertEqual(out, ["one", "two", "three"])
        XCTAssertEqual(translator.calls, ["一", "二", "三"])
        XCTAssertEqual(published.map { $0.0 }, [0, 1, 2])
    }

    func testMemoryHitSkipsTheEngine() async throws {
        let translator = StubTranslator()
        translator.answers = ["二": "two", "三": "three"]
        let memory = TranslationMemory()
        memory.put("一", "one")
        let out = try await SentenceTranslation.run(
            sentences: [sentence("一"), sentence("二")],
            translator: translator, memory: memory, onProgress: { _, _ in })
        XCTAssertEqual(out, ["one", "two"])
        // Only the gap went to the engine; the hit came from memory.
        XCTAssertEqual(translator.calls, ["二"])
    }

    func testFailureLeavesAGapAndTheRunGoesOn() async throws {
        let translator = StubTranslator()
        translator.answers = ["三": "three"]
        translator.failures = ["二"]
        let memory = TranslationMemory()
        let out = try await SentenceTranslation.run(
            sentences: [sentence("一"), sentence("二"), sentence("三")],
            translator: translator, memory: memory, onProgress: { _, _ in })
        XCTAssertEqual(out, ["", "", "three"])
        // An empty answer is never cached, so a re-read asks again.
        XCTAssertEqual(memory.size, 1)
    }

    func testEmptyAnswerIsNotCached() async throws {
        let translator = StubTranslator() // answers nothing: every sentence is ""
        let memory = TranslationMemory()
        let out = try await SentenceTranslation.run(
            sentences: [sentence("一")], translator: translator, memory: memory, onProgress: { _, _ in })
        XCTAssertEqual(out, [""])
        XCTAssertEqual(memory.size, 0)
    }

    func testCancellationStopsTheRun() async throws {
        final class CancelTranslator: SentenceTranslator {
            func translate(_ text: String) async throws -> String { throw CancellationError() }
        }
        let memory = TranslationMemory()
        var published = 0
        do {
            _ = try await SentenceTranslation.run(
                sentences: [sentence("一"), sentence("二")],
                translator: CancelTranslator(), memory: memory,
                onProgress: { _, _ in published += 1 })
            XCTFail("expected cancellation to surface")
        } catch is CancellationError {
            XCTAssertEqual(published, 0)
        }
    }
}

final class ShortGlossTests: XCTestCase {

    func testFirstSenseWins() {
        XCTAssertEqual(WordAnnotator.shortGloss("(bound form) to walk; to go, …"), "to walk")
    }

    func testRemarkSensesAreSkipped() {
        XCTAssertEqual(WordAnnotator.shortGloss("surname Chen; a surname"), "a surname")
    }

    func testAllRemarksFallBackToFirst() {
        // Every sense is a remark: the first one is returned rather than nothing.
        XCTAssertEqual(WordAnnotator.shortGloss("surname Wang"), "surname Wang")
    }

    func testCommaInsideBracketsDoesNotSplit() {
        XCTAssertEqual(WordAnnotator.shortGloss("to see (visit; look)"), "to see (visit; look)")
    }
}