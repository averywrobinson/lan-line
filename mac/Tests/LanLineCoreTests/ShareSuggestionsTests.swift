import XCTest
@testable import LanLineCore

/// The iPhone share sheet's suggestions row (beta.12): which computers are donated, and how a tap is read back.
final class ShareSuggestionsTests: XCTestCase {
    private func p(_ id: String, _ name: String) -> Partner { Partner(id: id, name: name, secret: "s", role: "connect", hosts: []) }

    func testOnlyRealDeviceIDs() {
        XCTAssertTrue(ShareSuggestions.eligible("3F2A9C1E-77B0-4C1D-9E2F-0A1B2C3D4E5F"))
        XCTAssertFalse(ShareSuggestions.eligible("pairing-1a2b3c4d"), "a pairing in progress changes its id")
        XCTAssertFalse(ShareSuggestions.eligible("legacy"))
        XCTAssertFalse(ShareSuggestions.eligible(""))
    }

    func testRecipientsOfASend() {
        let ps = [p("mac-1", "Sam's MacBook Pro"), p("pc-1", "STUDIO-PC"), p("pairing-9f9f9f9f", "New computer")]
        XCTAssertEqual(ShareSuggestions.recipients(sentTo: "pc-1", partners: ps).map(\.id), ["pc-1"])
        XCTAssertEqual(ShareSuggestions.recipients(sentTo: nil, partners: ps).map(\.id), ["mac-1", "pc-1"], "everyone: each computer, no placeholder")
        XCTAssertEqual(ShareSuggestions.recipients(sentTo: "gone", partners: ps).map(\.id), [])
    }

    func testTapReadsBackOnlyAPairedComputer() {
        XCTAssertEqual(ShareSuggestions.target(conversationID: "pc-1", partnerIDs: ["mac-1", "pc-1"]), "pc-1")
        XCTAssertNil(ShareSuggestions.target(conversationID: "pc-1", partnerIDs: ["mac-1"]), "forgotten since: ask as usual")
        XCTAssertNil(ShareSuggestions.target(conversationID: nil, partnerIDs: ["mac-1"]))
        XCTAssertNil(ShareSuggestions.target(conversationID: "pairing-1a2b3c4d", partnerIDs: ["pairing-1a2b3c4d"]))
    }

    func testPictureFromTheName() {
        XCTAssertEqual(ShareSuggestions.symbol(forName: "Sam's MacBook Pro"), "laptopcomputer")
        XCTAssertEqual(ShareSuggestions.symbol(forName: "Studio iMac"), "desktopcomputer")
        XCTAssertEqual(ShareSuggestions.symbol(forName: "Mac mini"), "desktopcomputer")
        XCTAssertEqual(ShareSuggestions.symbol(forName: "Intel Mac"), "desktopcomputer")
        XCTAssertEqual(ShareSuggestions.symbol(forName: "STUDIO-PC"), "pc")
        XCTAssertEqual(ShareSuggestions.symbol(forName: "Machine Room"), "pc", "\"mac\" only as a word")
    }
}
