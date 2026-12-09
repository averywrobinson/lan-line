import XCTest
@testable import LanLineCore

/// beta.14: long text shown as a compact card. The same cases are in the PC tests ("pasted text: …").
final class PastedTextTests: XCTestCase {
    func testWhenItBecomesACard() {
        XCTAssertFalse(PastedText.isLong("hello"))
        XCTAssertFalse(PastedText.isLong(String(repeating: "a", count: 1_499)))
        XCTAssertTrue(PastedText.isLong(String(repeating: "a", count: 1_500)))
        XCTAssertFalse(PastedText.isLong(Array(repeating: "x", count: 24).joined(separator: "\n")))
        XCTAssertTrue(PastedText.isLong(Array(repeating: "x", count: 25).joined(separator: "\n")))
        XCTAssertFalse(PastedText.isLong(Array(repeating: "x", count: 24).joined(separator: "\n") + "\n"), "a final line break isn't a line")
    }

    func testSummaryAndLabel() {
        let text = "\n\n" + (1...214).map { "line \($0)" }.joined(separator: "\r\n") + "\n"
        let s = PastedText.summary(text)
        XCTAssertEqual(s.lines, 216)
        XCTAssertEqual(s.preview, (1...6).map { "line \($0)" }.joined(separator: "\n"), "leading blank lines skipped")
        XCTAssertFalse(s.looksLikeCode)
        XCTAssertEqual(PastedText.summary("one").label, "1 line · 3 bytes")
        XCTAssertEqual(PastedText.summary(String(repeating: "é", count: 4_900)).label, "1 line · 9.8 KB", "bytes, not characters")
        XCTAssertEqual(PastedText.size(1_234_567), "1.2 MB")
        XCTAssertEqual(PastedText.count(1_204, "line"), "1,204 lines")
        XCTAssertEqual(PastedText.size(999), "999 bytes")
        XCTAssertEqual(PastedText.size(1_000), "1.0 KB")
    }

    func testPreviewCutsLongLines() {
        let s = PastedText.summary(String(repeating: "w", count: 300) + "\nnext")
        XCTAssertEqual(s.preview, String(repeating: "w", count: 200) + "…\nnext")
    }

    func testCodeIsMonospaced() {
        let code = "func a() {\n    let x = 1;\n    return x\n}\n\nclass B {\n}"
        XCTAssertTrue(PastedText.summary(code).looksLikeCode)
        XCTAssertFalse(PastedText.summary("Dear Sam,\nthanks for the notes.\nSee you Friday.\nAvery").looksLikeCode)
    }
}
