import XCTest
@testable import LanLineCore

/// beta.13: two reconnect bugs from a real iPhone test on plain Wi-Fi (2026-12-08).
/// 1. After pairing again, both sides said "Reconnecting…" while sending still worked.
/// 2. Back on the network it was paired on, the iPhone never found the Mac again until it was paired again.

/// What the apps do with Hub events: run them through a PairingBook on a "main" queue, carry out its effects,
/// and keep each partner's up state (PhoneModel / the Mac Model / MainWindow do the same).
final class AppSim: @unchecked Sendable {
    let main: DispatchQueue
    private(set) var book: PairingBook
    private(set) var up: [String: Bool] = [:]
    var hub: Hub!

    init(_ tag: String, peers: [Partner]) {
        main = DispatchQueue(label: "sim-main-\(tag)")
        var c = DeviceConfig(); c.peers = peers
        book = PairingBook(config: c)
    }

    func deliver(_ raw: HubEvent) { main.async { self.handle(raw) } }
    func begin(_ p: Partner) { main.sync { book.begin(p) } }
    func isUp(_ id: String) -> Bool { main.sync { up[id] ?? false } }

    private func handle(_ raw: HubEvent) {
        let (e, fx) = book.handle(raw)
        for f in fx {
            switch f {
            case .hubRemove(let id): hub.remove(id); up[id] = nil
            case .hubReplaced(let id): hub.remove(id, replaced: true); up[id] = nil
            case .hubRename(let o, let n): hub.rename(partner: o, to: n)
            case .renamedLocally(let o, let n): if let v = up.removeValue(forKey: o) { up[n] = v }
            case .save, .finished: break
            }
        }
        switch e {
        case .connected(let p, _): up[p] = true
        case .disconnected(let p, _): up[p] = false
        default: break
        }
    }
}

final class ReconnectTests: XCTestCase {
    /// Bug 1: pairing again with a computer already paired replaces the older pairing (same device id). The older
    /// pairing's last events ("forgotten", its link stopping) used to arrive after the new pairing's "connected"
    /// under the same id, so the window showed the partner as away while the new link worked.
    func testPairingAgainLeavesBothSidesConnected() async throws {
        let old = Secrets.newToken(), code = "REPAIR1234"
        let mac = AppSim("mac", peers: [Partner(id: "device-phone", name: "Phone", secret: old, role: "listen", hosts: [])])
        let rm = HubRecorder()
        mac.hub = Hub(config: hubConfig("Mac", device: "device-mac1"), partners: mac.book.config.peers) { e in rm.add(e); mac.deliver(e) }
        mac.hub.start(); defer { mac.hub.stop() }
        await waitUntil(5, "Mac listening") { rm.port != nil }
        let port = rm.port
        let phone = AppSim("phone", peers: [Partner(id: "device-mac1", name: "Mac", secret: old, role: "connect", hosts: ["127.0.0.1"], port: port)])
        phone.hub = Hub(config: hubConfig("Phone", device: "device-phone"), partners: phone.book.config.peers) { e in phone.deliver(e) }
        phone.hub.start(); defer { phone.hub.stop() }
        await waitUntil(10, "first pairing up") { mac.isUp("device-phone") && phone.isUp("device-mac1") }

        // Pair again: both sides start a new pairing with a one-time code, the older one still saved.
        let mp = Partner(id: "pairing-m", name: "New computer", secret: code, role: "listen", hosts: [])
        mac.begin(mp); mac.hub.add(mp, pairing: true)
        let pp = Partner(id: "pairing-p", name: "Mac", secret: code, role: "connect", hosts: ["127.0.0.1"], port: port)
        phone.begin(pp); phone.hub.add(pp, pairing: true)

        await waitUntil(10, "new pairing saved on both") {
            mac.main.sync { mac.book.config.peers.map(\.id) == ["device-phone"] && mac.book.pending == nil }
                && phone.main.sync { phone.book.config.peers.map(\.id) == ["device-mac1"] && phone.book.pending == nil }
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)   // let every late event land
        XCTAssertTrue(mac.isUp("device-phone"), "the Mac shows the iPhone connected")
        XCTAssertTrue(phone.isUp("device-mac1"), "the iPhone shows the Mac connected")
        XCTAssertTrue(mac.hub.connectedPartners.contains("device-phone"))
        XCTAssertTrue(phone.hub.connectedPartners.contains("device-mac1"))
    }

    /// Forgetting a computer (not pairing again) still tells the window it went away.
    func testForgetStillReportsDisconnected() async throws {
        let s = Secrets.newToken()
        let rl = HubRecorder(), rd = HubRecorder()
        let l = Hub(config: hubConfig("L", device: "device-llll"), partners: [Partner(id: "device-dddd", name: "D", secret: s, role: "listen", hosts: [])]) { rl.add($0) }
        l.start(); defer { l.stop() }
        await waitUntil(5, "listening") { rl.port != nil }
        let d = Hub(config: hubConfig("D", device: "device-dddd"), partners: [Partner(id: "device-llll", name: "L", secret: s, role: "connect", hosts: ["127.0.0.1"], port: rl.port)]) { rd.add($0) }
        d.start(); defer { d.stop() }
        await waitUntil(10, "up") { rl.connected("device-dddd") }
        l.remove("device-dddd")
        await waitUntil(5, "forgotten reported") { rl.all.contains(.disconnected(partner: "device-dddd", reason: "forgotten")) }
        XCTAssertEqual(rl.all.filter { if case .disconnected(let p, _) = $0 { return p == "device-dddd" }; return false }.count, 1,
                       "one disconnect: the stopped Session's own is not passed on as well")
    }

    /// Bug 2: a `.local` name resolves to IPv6 first on a network with IPv6 (a Mac's own name, "localhost"), but
    /// Lan-Line listens on IPv4 only, so the name never connected. Dial its IPv4 address.
    func testDialsANameThatResolvesToIPv6First() async throws {
        let s = Secrets.newToken()
        let rl = HubRecorder(), rd = HubRecorder()
        let l = Hub(config: hubConfig("L6", device: "device-l666"), partners: [Partner(id: "device-d666", name: "D", secret: s, role: "listen", hosts: [])]) { rl.add($0) }
        l.start(); defer { l.stop() }
        await waitUntil(5, "listening") { rl.port != nil }
        let d = Hub(config: hubConfig("D6", device: "device-d666"), partners: [Partner(id: "device-l666", name: "L", secret: s, role: "connect", hosts: ["localhost"], port: rl.port)]) { rd.add($0) }
        d.start(); defer { d.stop() }
        await waitUntil(8, "connected through a name that resolves to ::1 first") { rd.connected("device-l666") }
    }

    /// Bug 2: the iPhone keeps the computer's `.local` name whatever addresses arrive, so it can always find it again.
    func testAddressMergeKeepsTheLocalName() throws {
        var c = DeviceConfig()
        c.peers = [Partner(id: "device-mac1", name: "Mac", secret: Secrets.newToken(), role: "connect", hosts: ["Mac.local", "10.9.0.4"])]
        var book = PairingBook(config: c)
        // A Mac started on another network: six other addresses, its name last.
        _ = book.handle(.peerAddresses(partner: "device-mac1", ["10.1.0.2", "10.1.0.3", "100.64.0.9", "192.168.64.1", "192.168.65.1", "10.1.0.4", "Mac.local"]))
        let hosts = book.config.peers[0].hosts
        XCTAssertEqual(hosts.count, 6)
        XCTAssertTrue(hosts.contains("Mac.local"), "the .local name survives the cap: \(hosts)")
        XCTAssertEqual(hosts.first, "10.1.0.2", "the newest addresses come first")
    }

    /// Bug 2: a computer that moved tells a partner already connected its new addresses (it used to give out the
    /// ones it had when it started, so the iPhone's saved list went stale).
    func testNewAddressesReachAConnectedPartner() async throws {
        let s = Secrets.newToken()
        let rl = HubRecorder(), rd = HubRecorder()
        var lc = hubConfig("LA", device: "device-laaa"); lc.advertise = ["10.0.0.5", "Mac.local"]
        let l = Hub(config: lc, partners: [Partner(id: "device-daaa", name: "D", secret: s, role: "listen", hosts: [])]) { rl.add($0) }
        l.start(); defer { l.stop() }
        await waitUntil(5, "listening") { rl.port != nil }
        let d = Hub(config: hubConfig("DA", device: "device-daaa"), partners: [Partner(id: "device-laaa", name: "L", secret: s, role: "connect", hosts: ["127.0.0.1"], port: rl.port)]) { rd.add($0) }
        d.start(); defer { d.stop() }
        await waitUntil(10, "first addresses") { rd.all.contains(.peerAddresses(partner: "device-laaa", ["10.0.0.5", "Mac.local"])) }
        l.setAdvertise(["10.7.0.8", "Mac.local"])
        await waitUntil(5, "new addresses") { rd.all.contains(.peerAddresses(partner: "device-laaa", ["10.7.0.8", "Mac.local"])) }
        l.setAdvertise(["10.7.0.8", "Mac.local"])   // unchanged: nothing more is sent
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(rd.all.filter { if case .peerAddresses = $0 { return true }; return false }.count, 2)
    }
}
