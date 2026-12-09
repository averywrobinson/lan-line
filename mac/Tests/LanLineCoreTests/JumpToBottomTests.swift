import XCTest
@testable import LanLineCore

/// beta.15: the "Jump to bottom" button. The same cases are in the PC tests ("jump to bottom: …").
final class JumpToBottomTests: XCTestCase {
    func testShowsPastHalfTheFeedOrTwoHundredPoints() {
        XCTAssertFalse(JumpToBottom.shows(distance: 0, visible: 600))
        XCTAssertFalse(JumpToBottom.shows(distance: 300, visible: 600), "half of 600 is 300: not past it")
        XCTAssertTrue(JumpToBottom.shows(distance: 301, visible: 600))
        XCTAssertFalse(JumpToBottom.shows(distance: 150, visible: 240), "a short window still needs 200 points")
        XCTAssertTrue(JumpToBottom.shows(distance: 201, visible: 240))
    }

    func testLabel() {
        XCTAssertEqual(JumpToBottom.label(newCount: 0), "Jump to bottom")
        XCTAssertEqual(JumpToBottom.label(newCount: 3), "Jump to bottom · 3 new")
    }

    func testArrivals() {
        XCTAssertEqual(JumpToBottom.arrival(away: false, incoming: true), .scroll)
        XCTAssertEqual(JumpToBottom.arrival(away: false, incoming: nil), .scroll)
        XCTAssertEqual(JumpToBottom.arrival(away: true, incoming: false), .scroll, "your own send goes to the bottom")
        XCTAssertEqual(JumpToBottom.arrival(away: true, incoming: true), .count)
        XCTAssertEqual(JumpToBottom.arrival(away: true, incoming: nil), .stay)
    }

    func testSeveralArrivalsAtOnce() {
        XCTAssertTrue(JumpToBottom.arrivals(away: true, incoming: [true, true]) == (false, 2), "two received together count as 2")
        XCTAssertTrue(JumpToBottom.arrivals(away: true, incoming: [true, nil]) == (false, 1))
        XCTAssertTrue(JumpToBottom.arrivals(away: true, incoming: [true, false]) == (true, 0), "your own send goes to the bottom")
        XCTAssertTrue(JumpToBottom.arrivals(away: false, incoming: [true, true]) == (true, 0))
        XCTAssertEqual(Array(JumpToBottom.newRows(["a", "b", "c", "d"], after: "b")), ["c", "d"])
        XCTAssertEqual(Array(JumpToBottom.newRows(["a", "b"], after: "b")), [])
        XCTAssertEqual(Array(JumpToBottom.newRows(["x", "y"], after: "gone")), ["x", "y"])
    }
}
