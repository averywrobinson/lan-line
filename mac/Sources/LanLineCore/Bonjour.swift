import Foundation
import Network
#if canImport(dnssd)
import dnssd
#endif
#if os(macOS)
import SystemConfiguration
#endif

/// Finding a partner that moved, with Bonjour (beta.12). The UDP probe (`Discovery`) needs broadcast, which an
/// iPhone app can't send, so an iPhone whose computer got a new address kept dialling the old ones. Now a computer
/// that waits for partners also advertises `_lanline._tcp` on its port, and the iPhone browses for it.
///
/// The TXT record holds only what the UDP answer already gives anyone who asks: this device id, the pair ids of the
/// partners that dial it (a hash of each pairing's secret, never the secret), and this computer's `.local` host
/// name. A forged advert can at most make a partner dial the wrong place, where the encrypted handshake fails
/// (wrong secret), exactly as for a forged UDP answer.
public enum Bonjour {
    public static let serviceType = "_lanline._tcp"

    /// The TXT record for this computer.
    public static func txt(device: String, pairIDs: [String], host: String?) -> [String: String] {
        var t = ["v": "1", "dev": device]
        let pairs = pairIDs.filter(isPairID).prefix(DeviceConfig.maxPartners + 1)
        if !pairs.isEmpty { t["pairs"] = pairs.joined(separator: ",") }
        if let h = host, Session.isLocalHostName(h) { t["host"] = h }
        return t
    }

    /// One advert back to found computers, in the shape `Hub.found` matches (one per pair id, like the UDP
    /// answers). Without a usable host name in the TXT there is nothing to dial: empty.
    public static func peers(name: String, txt: [String: String], port: UInt16) -> [DiscoveredPeer] {
        guard txt["v"] == "1", let host = txt["host"], Session.isLocalHostName(host), port > 0 else { return [] }
        let dev = txt["dev"].flatMap { Session.isDeviceID($0) ? $0 : nil }
        let pairs = (txt["pairs"] ?? "").split(separator: ",").map(String.init).filter(isPairID).prefix(DeviceConfig.maxPartners + 1)
        guard dev != nil || !pairs.isEmpty else { return [] }
        let n = String(name.prefix(64))
        if pairs.isEmpty { return [DiscoveredPeer(name: n, host: host, port: port, pairID: "", device: dev)] }
        return pairs.map { DiscoveredPeer(name: n, host: host, port: port, pairID: $0, device: dev) }
    }

    /// This computer's addresses as it gives them to partners and puts them in a pairing link: the first three
    /// IPv4 addresses, then its `.local` name (so it stays within the link's four), then the rest.
    public static func addresses(_ ips: [String], host: String?) -> [String] {
        guard let h = host, Session.isLocalHostName(h), !ips.contains(h) else { return ips }
        return Array(ips.prefix(3)) + [h] + ips.dropFirst(3)
    }

    static func isPairID(_ s: String) -> Bool { (1...16).contains(s.count) && s.allSatisfy(\.isHexDigit) }

    /// This Mac's Bonjour host name ("Toms-MacBook-Pro.local"), the same on every network. nil elsewhere.
    public static func localHostName() -> String? {
        #if os(macOS)
        guard let n = SCDynamicStoreCopyLocalHostName(nil) as String?, !n.isEmpty else { return nil }
        let h = n + ".local"
        return Session.isLocalHostName(h) ? h : nil
        #else
        return nil
        #endif
    }
}

#if canImport(dnssd)
/// Advertises this computer as `_lanline._tcp` (DNS-SD, so no run loop). Update the TXT when partners change;
/// close when done.
public final class BonjourAdvert: @unchecked Sendable {
    private var ref: DNSServiceRef?
    private let queue: DispatchQueue

    /// nil when the system refused (no mDNSResponder, a sandbox without the rights): Lan-Line works as before.
    public init?(name: String, port: UInt16, txt: [String: String], queue: DispatchQueue) {
        self.queue = queue
        var r: DNSServiceRef?
        let record = Self.record(txt)
        let err = record.withUnsafeBytes { buf in
            DNSServiceRegister(&r, 0, 0, String(name.prefix(63)), Bonjour.serviceType, nil, nil, port.bigEndian,
                               UInt16(buf.count), buf.baseAddress, nil, nil)
        }
        guard err == kDNSServiceErr_NoError, let r else { return nil }
        DNSServiceSetDispatchQueue(r, queue)
        ref = r
    }

    /// Replace the TXT record (a partner was added or forgotten).
    public func update(txt: [String: String]) {
        guard let ref else { return }
        let record = Self.record(txt)
        _ = record.withUnsafeBytes { buf in DNSServiceUpdateRecord(ref, nil, 0, UInt16(buf.count), buf.baseAddress, 0) }
    }

    public func close() {
        if let ref { DNSServiceRefDeallocate(ref) }
        ref = nil
    }

    deinit { close() }

    /// TXT wire format: each "key=value" as a length byte and its bytes, sorted so the record is stable.
    static func record(_ txt: [String: String]) -> Data {
        var d = Data()
        for (k, v) in txt.sorted(by: { $0.key < $1.key }) {
            let entry = Array("\(k)=\(v)".utf8.prefix(255))
            d.append(UInt8(entry.count)); d.append(contentsOf: entry)
        }
        return d
    }
}
#endif

/// Browses for `_lanline._tcp` (the iPhone, which can't send UDP broadcasts) and hands what it finds to `found`,
/// on `queue`, each time the results change. Needs NSBonjourServices = ["_lanline._tcp"] in an iOS Info.plist.
public final class BonjourBrowser: @unchecked Sendable {
    private let browser: NWBrowser
    private let queue: DispatchQueue
    /// The latest results, for callers that retry on a timer.
    public private(set) var latest: [DiscoveredPeer] = []
    /// The iPhone's Local Network permission is off: the browser waits with "policy denied" (beta.14, the trouble alert).
    public private(set) var denied = false

    public init(queue: DispatchQueue, found: @escaping @Sendable ([DiscoveredPeer]) -> Void) {
        self.queue = queue
        browser = NWBrowser(for: .bonjourWithTXTRecord(type: Bonjour.serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let peers = results.flatMap { Self.peers($0) }
            self?.latest = peers
            found(peers)
        }
        browser.stateUpdateHandler = { [weak self] state in
            switch state {
            case .waiting(let e), .failed(let e): self?.denied = Self.isPolicyDenied(e)
            case .ready: self?.denied = false
            default: break
            }
        }
        browser.start(queue: queue)
    }

    static func isPolicyDenied(_ e: NWError) -> Bool {
        if case .dns(let code) = e { return code == -65570 }   // kDNSServiceErr_PolicyDenied
        return false
    }

    static func peers(_ r: NWBrowser.Result) -> [DiscoveredPeer] {
        guard case .service(let name, _, _, _) = r.endpoint, case .bonjour(let rec) = r.metadata else { return [] }
        // The port isn't in the browse result (only after resolving); partners keep the port they were paired on,
        // which is what `Hub.found` dials anyway.
        return Bonjour.peers(name: name, txt: rec.dictionary, port: LanLineConfig.defaultPort)
    }

    public func cancel() { browser.cancel() }
    deinit { browser.cancel() }
}
