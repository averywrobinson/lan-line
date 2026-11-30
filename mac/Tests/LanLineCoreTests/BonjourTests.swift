import XCTest
@testable import LanLineCore

/// Finding a moved partner without UDP broadcast (beta.12): Bonjour adverts, `.local` host names, and the Hub
/// dialling what a browser found. The PC runs the host-name and TXT cases too ("bonjour").
final class BonjourTests: XCTestCase {
    func testLocalHostNames() {
        for ok in ["Toms-MacBook-Pro.local", "studio.local", "A1.LOCAL", "mac-mini-2.local"] { XCTAssertTrue(Session.isLocalHostName(ok), ok) }
        for bad in ["example.com", "local", ".local", "-bad.local", "bad-.local", "a..local", "sp ace.local", "evil.local.example.com",
                    "ümlaut.local", "x/y.local", String(repeating: "a", count: 64) + ".local", "192.168.1.5"] {
            XCTAssertFalse(Session.isLocalHostName(bad), bad)
        }
        XCTAssertTrue(Session.isDialableHost("192.168.1.5"))
        XCTAssertTrue(Session.isDialableHost("Toms-MacBook-Pro.local"))
        XCTAssertFalse(Session.isDialableHost("attacker.example.com"), "only addresses and .local names from a partner")
    }

    func testPairLinkTakesALocalName() throws {
        let link = PairLink(code: "7QK4M2XH9C", name: "Studio Mac", port: 47830, hosts: ["192.168.1.20", "Studio-Mac.local"])
        let back = try XCTUnwrap(PairLink.parse(link.url))
        XCTAssertEqual(back.hosts, ["192.168.1.20", "Studio-Mac.local"])
        XCTAssertTrue(back.isLocal, ".local only resolves on the local network")
        XCTAssertNotNil(PairLink.parse("lanline://pair?v=1&c=7QK4M2XH9C&n=M&p=47830&h=Studio-Mac.local"), "a name alone is enough")
        XCTAssertNil(PairLink.parse("lanline://pair?v=1&c=7QK4M2XH9C&n=M&p=47830&h=evil.example.com"), "no other names")
    }

    func testAddressOrder() {
        XCTAssertEqual(Bonjour.addresses(["10.0.0.2"], host: "M.local"), ["10.0.0.2", "M.local"])
        XCTAssertEqual(Bonjour.addresses(["a", "b", "c", "d", "e"], host: "M.local"), ["a", "b", "c", "M.local", "d", "e"], "within a link's four")
        XCTAssertEqual(Bonjour.addresses(["10.0.0.2"], host: nil), ["10.0.0.2"])
        XCTAssertEqual(Bonjour.addresses(["10.0.0.2"], host: "evil.example.com"), ["10.0.0.2"])
    }

    func testTxtHoldsNothingSecret() {
        let secret = Secrets.newToken()
        let pid = PairCode.pairID(token: secret)
        let t = Bonjour.txt(device: "device-abc12345", pairIDs: [pid, "not hex!"], host: "Studio-Mac.local")
        XCTAssertEqual(Set(t.keys), ["v", "dev", "pairs", "host"])
        XCTAssertEqual(t["pairs"], pid, "bad pair ids are left out")
        XCTAssertFalse(t.values.joined().contains(secret), "never the secret")
        XCTAssertFalse(t.values.joined().contains(String(secret.prefix(16))))
        XCTAssertNil(Bonjour.txt(device: "d-12345678", pairIDs: [], host: "evil.example.com")["host"])
        XCTAssertNil(Bonjour.txt(device: "d-12345678", pairIDs: [], host: nil)["pairs"])
        // the wire form: length-prefixed key=value, sorted
        XCTAssertEqual(BonjourAdvert.record(["v": "1", "dev": "d"]), Data([5]) + Data("dev=d".utf8) + Data([3]) + Data("v=1".utf8))
    }

    func testAdvertBackToPeers() {
        let t = ["v": "1", "dev": "device-abc12345", "pairs": "0a1b2c3d4e5f6071,ffffffff00000000", "host": "Studio-Mac.local"]
        let ps = Bonjour.peers(name: "Studio Mac", txt: t, port: 47830)
        XCTAssertEqual(ps.map(\.pairID), ["0a1b2c3d4e5f6071", "ffffffff00000000"], "one per pair id, like the UDP answers")
        XCTAssertTrue(ps.allSatisfy { $0.host == "Studio-Mac.local" && $0.device == "device-abc12345" && $0.port == 47830 })
        XCTAssertEqual(Bonjour.peers(name: "M", txt: ["v": "1", "dev": "device-abc12345", "host": "M.local"], port: 1).map(\.pairID), [""], "device id alone")
        XCTAssertEqual(Bonjour.peers(name: "M", txt: ["v": "1", "dev": "device-abc12345"], port: 1), [], "nothing to dial without a host")
        XCTAssertEqual(Bonjour.peers(name: "M", txt: ["v": "1", "dev": "device-abc12345", "host": "8.8.8.8"], port: 1), [], "an advert names a .local host, not an address")
        XCTAssertEqual(Bonjour.peers(name: "M", txt: ["v": "2", "dev": "device-abc12345", "host": "M.local"], port: 1), [], "unknown version")
        XCTAssertEqual(Bonjour.peers(name: "M", txt: ["v": "1", "dev": "bad id!", "host": "M.local"], port: 1), [], "no usable id")
    }

    /// The iPhone's case: a partner it dials moved; a browser result (here injected) names it, and the hub dials it there.
    func testFoundRedialsAMovedPartner() async throws {
        let secret = Secrets.newToken()
        let rl = HubRecorder(), rd = HubRecorder()
        let l = Hub(config: hubConfig("bj-l", device: "device-bjmac"), partners: [
            Partner(id: "device-phone", name: "Phone", secret: secret, role: "listen", hosts: [])]) { rl.add($0) }
        l.start(); defer { l.stop() }
        await waitUntil(5, "listening") { rl.port != nil }
        let d = Hub(config: hubConfig("bj-d", device: "device-phone"), partners: [
            Partner(id: "device-bjmac", name: "Mac", secret: secret, role: "connect", hosts: ["192.0.2.1"], port: rl.port)]) { rd.add($0) }
        d.start(); defer { d.stop() }
        try await Task.sleep(nanoseconds: 300_000_000)
        d.found([DiscoveredPeer(name: "Someone else", host: "192.0.2.9", port: 1, pairID: "0000000000000000", device: "device-other")])
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(rd.all.contains { if case .peerAddresses = $0 { return true }; return false }, "not ours: ignored")
        d.found([DiscoveredPeer(name: "Mac", host: "127.0.0.1", port: 47830, pairID: "", device: "device-bjmac")])
        await waitUntil(10, "found and connected") { rd.connected("device-bjmac") }
        XCTAssertTrue(rd.all.contains(.peerAddresses(partner: "device-bjmac", ["127.0.0.1", "192.0.2.1"])))
    }

    /// A listener tells its dialer its .local name along with its addresses (the dialer keeps it as a fallback).
    func testLocalNameReachesTheDialer() async throws {
        let secret = Secrets.newToken()
        let rl = HubRecorder(), rd = HubRecorder()
        var lc = hubConfig("bj-adv-l", device: "device-advmac"); lc.advertise = ["127.0.0.1", "Adv-Mac.local"]
        let l = Hub(config: lc, partners: [Partner(id: "device-advphone", name: "Phone", secret: secret, role: "listen", hosts: [])]) { rl.add($0) }
        l.start(); defer { l.stop() }
        await waitUntil(5, "listening") { rl.port != nil }
        let d = Hub(config: hubConfig("bj-adv-d", device: "device-advphone"), partners: [
            Partner(id: "device-advmac", name: "Mac", secret: secret, role: "connect", hosts: ["127.0.0.1"], port: rl.port)]) { rd.add($0) }
        d.start(); defer { d.stop() }
        await waitUntil(10, "addresses heard") { rd.all.contains(.peerAddresses(partner: "device-advmac", ["127.0.0.1", "Adv-Mac.local"])) }
    }

    /// A real advert, found by a real browser on this Mac (mDNS on the machine itself).
    func testAdvertIsBrowsable() async throws {
        let q = DispatchQueue(label: "bonjour-test")
        let dev = "device-bjtest-\(UUID().uuidString.prefix(8))"
        let adv = try XCTUnwrap(BonjourAdvert(name: "Lan-Line test \(dev)", port: 47999,
                                              txt: Bonjour.txt(device: dev, pairIDs: ["0123456789abcdef"], host: "Test-Host.local"), queue: q))
        defer { adv.close() }
        let box = FoundBox()
        let b = BonjourBrowser(queue: q) { peers in box.set(peers) }
        defer { b.cancel() }
        await waitUntil(10, "advert seen") { box.get().contains { $0.device == dev && $0.pairID == "0123456789abcdef" && $0.host == "Test-Host.local" } }
        adv.update(txt: Bonjour.txt(device: dev, pairIDs: ["0123456789abcdef", "fedcba9876543210"], host: "Test-Host.local"))
        await waitUntil(10, "TXT updated") { box.get().contains { $0.device == dev && $0.pairID == "fedcba9876543210" } }
    }

    private final class FoundBox: @unchecked Sendable {
        private let lock = NSLock(); private var peers: [DiscoveredPeer] = []
        func set(_ p: [DiscoveredPeer]) { lock.lock(); peers = p; lock.unlock() }
        func get() -> [DiscoveredPeer] { lock.lock(); defer { lock.unlock() }; return peers }
    }
}
