import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Why a paired computer can't be reached, in plain words (beta.14). Each app gathers facts (its network, a VPN, the
/// iPhone's Local Network permission, the PC's network category, what discovery saw, how the last dial ended); this
/// turns them into at most one diagnosis. Nothing is checked over the internet. Isolation and firewalls are inferred
/// from silence, so those messages say "may". Same rules and words as ConnectionDoctor.cs (tests pin both).
public enum ConnectionDoctor {
    /// A partner must be unreachable this long before anything is said (a reconnect usually takes a few seconds).
    public static let after: TimeInterval = 30

    /// How a dial ended, from the status text the Session reports.
    public enum Dial: String, Sendable, Equatable { case refused, timedOut, noRoute, noName, other }

    public static func classify(_ status: String) -> Dial? {
        let s = status.lowercased()
        if s.hasPrefix("dialing ") || s.isEmpty { return nil }
        if s.contains("refused") { return .refused }
        if s.contains("timeout") || s.contains("timed out") { return .timedOut }
        if s.contains("no route") || s.contains("unreachable network") || s.contains("network is unreachable") || s.contains("host is down") { return .noRoute }
        if s.contains("nodename nor servname") || s.contains("no such host") || s.contains("not known") || s.contains("name or service") { return .noName }
        if s.contains("unreachable") { return .other }
        return nil
    }

    public struct Interface: Sendable, Equatable {
        public let name: String
        public let addr: String
        public let prefix: Int
        public init(name: String, addr: String, prefix: Int) { self.name = name; self.addr = addr; self.prefix = prefix }
        /// A tunnel (VPN) rather than Wi-Fi or Ethernet.
        public var isTunnel: Bool {
            let n = name.lowercased()
            return ["utun", "ipsec", "ppp", "tun", "tap", "wg", "tailscale", "wireguard", "zerotier", "nordlynx"].contains { n.hasPrefix($0) }
                || ConnectionDoctor.isCGNAT(addr)
        }
    }

    public struct Partner: Sendable, Equatable {
        public let name: String
        /// The partner's last known addresses (IPv4 and .local names; only IPv4 is compared).
        public let addresses: [String]
        /// This computer dials it (so `lastDial` means something).
        public let dials: Bool
        /// Discovery (UDP probe or Bonjour) saw it while it was unreachable.
        public let seen: Bool
        public let lastDial: Dial?
        public let downFor: TimeInterval
        public init(name: String, addresses: [String], dials: Bool, seen: Bool, lastDial: Dial?, downFor: TimeInterval) {
            self.name = name; self.addresses = addresses; self.dials = dials; self.seen = seen; self.lastDial = lastDial; self.downFor = downFor
        }
    }

    public struct Facts: Sendable, Equatable {
        /// "Mac", "iPhone" or "PC": the messages say "This Mac…".
        public var device: String
        public var interfaces: [Interface]
        public var partners: [Partner]
        /// iPhone: the Local Network permission is off.
        public var localNetworkDenied = false
        /// Windows: this computer's network is set to Public.
        public var publicNetwork = false
        public init(device: String, interfaces: [Interface], partners: [Partner]) {
            self.device = device; self.interfaces = interfaces; self.partners = partners
        }
    }

    public enum Action: String, Sendable, Equatable { case openLocalNetworkSettings, openNetworkSettings }

    public enum Problem: String, Sendable, Equatable { case offline, localNetworkDenied, publicNetwork, notAnswering, notRunning, differentNetwork, vpn, unreachable }

    public struct Diagnosis: Sendable, Equatable {
        public let problem: Problem
        public let message: String
        public let action: Action?
        /// Shown once per problem and network: dismissing it hides it until either changes.
        public let key: String
    }

    public static func diagnose(_ f: Facts) -> Diagnosis? {
        let down = f.partners.filter { $0.downFor >= after }.sorted { $0.downFor > $1.downFor }
        guard let p = down.first else { return nil }
        let lan = f.interfaces.filter { !$0.isTunnel }
        let net = lan.map { "\(subnetLabel($0.addr))/\($0.prefix)" }.sorted().joined(separator: ",")
        func make(_ problem: Problem, _ message: String, _ action: Action? = nil) -> Diagnosis {
            Diagnosis(problem: problem, message: message, action: action, key: "\(problem.rawValue)|\(net)")
        }
        let me = "This \(f.device)"
        if lan.isEmpty, f.interfaces.isEmpty {
            return make(.offline, "\(me) isn't connected to a network, so it can't reach \(p.name).", .openNetworkSettings)
        }
        if f.localNetworkDenied {
            return make(.localNetworkDenied, "Lan-Line isn't allowed to find devices on your network. Turn on Local Network for Lan-Line in Settings.", .openLocalNetworkSettings)
        }
        if f.publicNetwork {
            return make(.publicNetwork, "This network is set to Public, so Windows blocks Lan-Line. Set it to Private in network settings.", .openNetworkSettings)
        }
        if p.seen {
            if p.lastDial == .refused { return make(.notRunning, "\(p.name) is on this network, but Lan-Line isn't open there.") }
            return make(.notAnswering, "\(p.name) is on this network but isn't answering. Its firewall may be blocking Lan-Line.")
        }
        if p.dials, p.lastDial == .refused {
            return make(.notRunning, "\(p.name) answered, but Lan-Line isn't open there.")
        }
        let theirs = p.addresses.filter(isIPv4)
        if !lan.isEmpty, !theirs.isEmpty, !theirs.contains(where: { a in lan.contains { sameSubnet(a, $0) } }) {
            return make(.differentNetwork, "\(me) is on \(subnetLabel(lan[0].addr)), but \(p.name) was last seen on \(subnetLabel(theirs[0])). They may be on different networks.")
        }
        if let v = vpnName(f.interfaces) {
            return make(.vpn, "\(v) is on. If it sends all traffic through it, devices on this network can't be reached. Turn it off or allow local network access, then try again.")
        }
        guard p.dials else { return nil }   // it dials this one: nothing more this side can tell
        return make(.unreachable, "Can't reach \(p.name). Check that it's on and Lan-Line is open. If it is, this network may keep devices apart (guest networks often do); use your main network.")
    }

    /// "Tailscale" for its 100.64/10 address, else "A VPN"; nil when no tunnel has an IPv4 address.
    public static func vpnName(_ interfaces: [Interface]) -> String? {
        let t = interfaces.filter(\.isTunnel)
        guard !t.isEmpty else { return nil }
        if t.contains(where: { isCGNAT($0.addr) || $0.name.lowercased().hasPrefix("tailscale") }) { return "Tailscale" }
        return "A VPN"
    }

    static func isCGNAT(_ a: String) -> Bool {   // 100.64.0.0/10: Tailscale and other overlay networks
        guard let v = ipv4(a) else { return false }
        return v >> 22 == (100 << 2) | 1
    }

    static func isIPv4(_ a: String) -> Bool { ipv4(a) != nil }

    static func ipv4(_ a: String) -> UInt32? {
        let parts = a.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var v: UInt32 = 0
        for p in parts {
            guard let n = UInt32(p), n <= 255, p.count <= 3 else { return nil }
            v = v << 8 | n
        }
        return v
    }

    static func sameSubnet(_ a: String, _ i: Interface) -> Bool {
        guard let x = ipv4(a), let y = ipv4(i.addr), (1...32).contains(i.prefix) else { return false }
        let mask: UInt32 = i.prefix == 32 ? .max : ~(UInt32.max >> UInt32(i.prefix))
        return x & mask == y & mask
    }

    /// "192.168.4.x": the network, as people recognise it.
    static func subnetLabel(_ a: String) -> String {
        let parts = a.split(separator: ".")
        return parts.count == 4 ? parts.prefix(3).joined(separator: ".") + ".x" : a
    }

    #if canImport(Darwin)
    /// This device's IPv4 interfaces (up, not loopback, not link-local), tunnels included.
    public static func interfaces() -> [Interface] {
        var out: [Interface] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard let sa = i.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
                  i.ifa_flags & UInt32(IFF_UP) != 0, i.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
            let addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { String(cString: inet_ntoa($0.pointee.sin_addr)) }
            if addr.hasPrefix("169.254.") { continue }
            var prefix = 24
            if let m = i.ifa_netmask {
                let mask = m.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
                prefix = mask.nonzeroBitCount
            }
            out.append(Interface(name: String(cString: i.ifa_name), addr: addr, prefix: prefix))
        }
        return out
    }
    #endif
}

/// Keeps the facts the doctor needs from the hub's events (beta.14): since when each partner is down, how its last
/// dial ended, and when discovery last saw it. Feed it the events after PairingBook has resolved their ids.
public struct ConnectionWatch: Sendable, Equatable {
    /// Discovery counts as "seen" for this long.
    public static let seenFor: TimeInterval = 60
    private var downSince: [String: Date] = [:]
    private var lastDial: [String: ConnectionDoctor.Dial] = [:]
    private var seenAt: [String: Date] = [:]

    public init() {}

    /// At launch every partner is down until it connects.
    public mutating func start(_ ids: [String], now: Date = Date()) { for id in ids where downSince[id] == nil { downSince[id] = now } }

    public mutating func handle(_ e: HubEvent, now: Date = Date()) {
        switch e {
        case .connected(let p, _): downSince[p] = nil; lastDial[p] = nil; seenAt[p] = nil
        case .disconnected(let p, let reason):
            if reason == "forgotten" { forget(p) } else if downSince[p] == nil { downSince[p] = now }
        case .status(let p, let s): if !p.isEmpty, let d = ConnectionDoctor.classify(s) { lastDial[p] = d }
        default: break
        }
    }

    /// Re-paired or renamed: the old id's history goes.
    public mutating func forget(_ id: String) { downSince[id] = nil; lastDial[id] = nil; seenAt[id] = nil }

    public mutating func saw(_ ids: Set<String>, now: Date = Date()) { for id in ids { seenAt[id] = now } }

    public func partners(_ list: [Partner], up: Set<String>, now: Date = Date()) -> [ConnectionDoctor.Partner] {
        list.compactMap { p in
            guard !up.contains(p.id), let since = downSince[p.id] else { return nil }
            let seen = seenAt[p.id].map { now.timeIntervalSince($0) <= Self.seenFor } ?? false
            return ConnectionDoctor.Partner(name: p.name, addresses: p.hosts, dials: p.connects, seen: seen,
                                            lastDial: lastDial[p.id], downFor: now.timeIntervalSince(since))
        }
    }
}
