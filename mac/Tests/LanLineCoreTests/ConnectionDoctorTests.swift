import XCTest
@testable import LanLineCore

/// beta.14: the connection-trouble alert. The same cases are in the PC tests ("doctor: …").
final class ConnectionDoctorTests: XCTestCase {
    typealias D = ConnectionDoctor
    let wifi = D.Interface(name: "en0", addr: "192.168.1.20", prefix: 24)
    let tailscale = D.Interface(name: "utun4", addr: "100.101.102.103", prefix: 32)

    func pc(seen: Bool = false, dial: D.Dial? = .timedOut, down: TimeInterval = 45, dials: Bool = true, at: [String] = ["192.168.1.30", "Studio-PC.local"]) -> D.Partner {
        D.Partner(name: "Studio PC", addresses: at, dials: dials, seen: seen, lastDial: dial, downFor: down)
    }

    func diagnose(_ i: [D.Interface], _ p: [D.Partner], device: String = "Mac", denied: Bool = false, pub: Bool = false) -> D.Diagnosis? {
        var f = D.Facts(device: device, interfaces: i, partners: p)
        f.localNetworkDenied = denied
        f.publicNetwork = pub
        return D.diagnose(f)
    }

    func testClassifiesDialOutcomes() {
        XCTAssertEqual(D.classify("unreachable: Connection refused"), .refused)
        XCTAssertEqual(D.classify("unreachable 192.168.1.30: No connection could be made because the target machine actively refused it."), .refused)
        XCTAssertEqual(D.classify("dial timeout (192.168.1.30)"), .timedOut)
        XCTAssertEqual(D.classify("unreachable 192.168.1.30: dial timeout"), .timedOut)
        XCTAssertEqual(D.classify("unreachable: No route to host"), .noRoute)
        XCTAssertEqual(D.classify("unreachable: nodename nor servname provided, or not known"), .noName)
        XCTAssertNil(D.classify("dialing 192.168.1.30"))
        XCTAssertNil(D.classify("Reconnecting…"))
    }

    func testQuietUntilThirtySeconds() {
        XCTAssertNil(diagnose([wifi], [pc(down: 29)]))
        XCTAssertNil(diagnose([wifi], []))
        XCTAssertEqual(diagnose([wifi], [pc(down: 30)])?.problem, .unreachable)
    }

    func testOffline() {
        let d = diagnose([], [pc()])
        XCTAssertEqual(d?.problem, .offline)
        XCTAssertEqual(d?.message, "This Mac isn't connected to a network, so it can't reach Studio PC.")
        XCTAssertEqual(d?.action, .openNetworkSettings)
    }

    func testPermissionAndPublicNetworkComeFirst() {
        XCTAssertEqual(diagnose([wifi], [pc(seen: true)], device: "iPhone", denied: true)?.action, .openLocalNetworkSettings)
        let d = diagnose([wifi], [pc()], device: "PC", pub: true)
        XCTAssertEqual(d?.problem, .publicNetwork)
        XCTAssertEqual(d?.message, "This network is set to Public, so Windows blocks Lan-Line. Set it to Private in network settings.")
    }

    func testSeenButNotAnswering() {
        XCTAssertEqual(diagnose([wifi], [pc(seen: true)])?.message, "Studio PC is on this network but isn't answering. Its firewall may be blocking Lan-Line.")
        XCTAssertEqual(diagnose([wifi], [pc(seen: true, dial: .refused)])?.message, "Studio PC is on this network, but Lan-Line isn't open there.")
        XCTAssertEqual(diagnose([wifi], [pc(dial: .refused)])?.problem, .notRunning, "a refusal means the computer is up")
    }

    func testDifferentNetwork() {
        let d = diagnose([D.Interface(name: "en0", addr: "10.0.1.7", prefix: 24)], [pc()])
        XCTAssertEqual(d?.problem, .differentNetwork)
        XCTAssertEqual(d?.message, "This Mac is on 10.0.1.x, but Studio PC was last seen on 192.168.1.x. They may be on different networks.")
        XCTAssertEqual(diagnose([D.Interface(name: "en0", addr: "192.168.0.9", prefix: 16)], [pc()])?.problem, .unreachable, "a /16 holds 192.168.1.30")
        XCTAssertEqual(diagnose([wifi], [pc(at: ["Studio-PC.local"])])?.problem, .unreachable, "only a name: nothing to compare")
    }

    func testVPN() {
        XCTAssertEqual(D.vpnName([wifi, tailscale]), "Tailscale")
        XCTAssertEqual(D.vpnName([wifi, D.Interface(name: "ipsec0", addr: "10.8.0.2", prefix: 24)]), "A VPN")
        XCTAssertNil(D.vpnName([wifi]))
        let d = diagnose([wifi, tailscale], [pc()])
        XCTAssertEqual(d?.problem, .vpn)
        XCTAssertEqual(d?.message, "Tailscale is on. If it sends all traffic through it, devices on this network can't be reached. Turn it off or allow local network access, then try again.")
        XCTAssertEqual(diagnose([tailscale], [pc()])?.problem, .vpn, "only a tunnel: not offline")
    }

    func testUnreachableOnlyForPartnersThisOneDials() {
        XCTAssertEqual(diagnose([wifi], [pc()])?.message, "Can't reach Studio PC. Check that it's on and Lan-Line is open. If it is, this network may keep devices apart (guest networks often do); use your main network.")
        XCTAssertNil(diagnose([wifi], [pc(dial: nil, dials: false)]), "it dials us: nothing this side can tell")
    }

    func testKeyFollowsTheNetwork() {
        let a = diagnose([wifi], [pc()])!.key
        XCTAssertEqual(a, "unreachable|192.168.1.x/24")
        XCTAssertNotEqual(a, diagnose([D.Interface(name: "en0", addr: "192.168.7.2", prefix: 16)], [pc()])!.key)
    }

    func testOldestOutageIsTheOneDescribed() {
        let mac = D.Partner(name: "Office Mac", addresses: ["192.168.1.40"], dials: true, seen: true, lastDial: .timedOut, downFor: 300)
        XCTAssertEqual(diagnose([wifi], [pc(), mac])?.message, "Office Mac is on this network but isn't answering. Its firewall may be blocking Lan-Line.")
    }
}

final class ConnectionWatchTests: XCTestCase {
    func testTracksOutagesDialsAndSightings() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        let pc = Partner(id: "device-pc", name: "Studio PC", secret: "s", role: "connect", hosts: ["192.168.1.30"])
        var w = ConnectionWatch()
        w.start([pc.id], now: t0)
        w.handle(.status(partner: pc.id, "dialing 192.168.1.30"), now: t0)
        w.handle(.status(partner: pc.id, "dial timeout (192.168.1.30)"), now: t0)
        var p = w.partners([pc], up: [], now: t0.addingTimeInterval(40))
        XCTAssertEqual(p, [ConnectionDoctor.Partner(name: "Studio PC", addresses: ["192.168.1.30"], dials: true, seen: false, lastDial: .timedOut, downFor: 40)])
        w.saw([pc.id], now: t0.addingTimeInterval(41))
        XCTAssertEqual(w.partners([pc], up: [], now: t0.addingTimeInterval(60)).first?.seen, true)
        XCTAssertEqual(w.partners([pc], up: [], now: t0.addingTimeInterval(102)).first?.seen, false, "a sighting goes stale after 60 s")
        XCTAssertEqual(w.partners([pc], up: [pc.id], now: t0.addingTimeInterval(60)), [], "connected: nothing to say")
        w.handle(.connected(partner: pc.id, name: "Studio PC"), now: t0.addingTimeInterval(70))
        XCTAssertEqual(w.partners([pc], up: [], now: t0.addingTimeInterval(80)), [], "connected clears the outage")
        w.handle(.disconnected(partner: pc.id, reason: "closed by peer"), now: t0.addingTimeInterval(90))
        w.handle(.disconnected(partner: pc.id, reason: "closed by peer"), now: t0.addingTimeInterval(100))
        p = w.partners([pc], up: [], now: t0.addingTimeInterval(130))
        XCTAssertEqual(p.first?.downFor, 40, "counted from the first drop")
        XCTAssertNil(p.first?.lastDial)
        w.handle(.disconnected(partner: pc.id, reason: "forgotten"), now: t0.addingTimeInterval(131))
        XCTAssertEqual(w.partners([pc], up: [], now: t0.addingTimeInterval(200)), [])
    }
}
