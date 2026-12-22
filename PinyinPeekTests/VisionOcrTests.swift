import XCTest
import UIKit

// The test target compiles the model and OCR sources directly (no host app).

/// The recogniser runs for real here: Vision needs no device-only hardware,
/// and a smoke test on a rendered sample is the only honest way to know the
/// request, the coordinate conversion and the per-character boxes all work —
/// the pieces a pure-logic suite cannot see.
final class VisionOcrTests: XCTestCase {

    private func sampleImage() throws -> (UIImage, CGImage) {
        for bundle in [Bundle.main, Bundle(for: VisionOcrTests.self)] {
            if let url = bundle.url(forResource: "menu-sample", withExtension: "jpg"),
               let image = UIImage(contentsOfFile: url.path),
               let cg = image.cgImage {
                return (image, cg)
            }
        }
        XCTFail("menu-sample.jpg is missing from the bundle — the resource dropped out of the test target")
        throw NSError(domain: "VisionOcrTests", code: 1)
    }

    func testRecognizesTheMenuSample() async throws {
        let (_, cg) = try sampleImage()
        let result = try await VisionOcr.recognize(image: cg)
        XCTAssertFalse(result.lines.isEmpty, "the recogniser read nothing")
        let text = result.text
        XCTAssertTrue(text.contains("糯米鸡"), "expected the item name, got: \(text)")
        XCTAssertTrue(text.contains("公园"), "expected the paragraph text, got: \(text)")
    }

    func testEveryCharacterCarriesABoxInsideTheImage() async throws {
        let (image, cg) = try sampleImage()
        let result = try await VisionOcr.recognize(image: cg)
        let bounds = CGRect(x: 0, y: 0, width: image.size.width * image.scale,
                            height: image.size.height * image.scale)
        for line in result.lines {
            XCTAssertFalse(line.chars.isEmpty)
            for c in line.chars {
                XCTAssertTrue(bounds.contains(c.box) || bounds.intersection(c.box).width > 0,
                              "character \(c.char) has a box outside the image: \(c.box)")
                XCTAssertGreaterThan(c.box.width, 0)
                XCTAssertGreaterThan(c.box.height, 0)
            }
        }
    }

    func testConfidenceFloorDropsUnsureLines() async throws {
        let (_, cg) = try sampleImage()
        let everything = try await VisionOcr.recognize(image: cg)
        let strict = try await VisionOcr.recognize(image: cg, minConfidence: 0.99)
        XCTAssertLessThanOrEqual(strict.lines.count, everything.lines.count)
    }

    func testSplitEvenlyFallbackIsHorizontalAware() {
        // The even split divides along the long axis: a tall box stacks its
        // characters top to bottom, a wide box lays them out left to right.
        let wide = CGRect(x: 0, y: 0, width: 120, height: 40)
        let tall = CGRect(x: 0, y: 0, width: 40, height: 120)
        let horizontalChars = VisionOcr.splitEvenlyForTesting("abc", box: wide)
        let verticalChars = VisionOcr.splitEvenlyForTesting("abc", box: tall)
        XCTAssertEqual(horizontalChars.map { $0.box.minX }, [0, 40, 80])
        XCTAssertEqual(verticalChars.map { $0.box.minY }, [0, 40, 80])
    }
}