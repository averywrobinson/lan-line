import Foundation
import CryptoKit
import Darwin

public struct LanLineConfig: Codable, Sendable, Equatable {
    public var port: UInt16
    public var token: String
    public var hosts: [String]?
    /// "listen" (wait for the other computer) or "connect" (dial it). Missing = this platform's default (listen on the Mac).
    public var role: String?
    /// The partner's name from the last connection, for "Waiting for …" while it is away.
    public var peer: String?

    public static let defaultPort: UInt16 = 47830

    public init(port: UInt16 = LanLineConfig.defaultPort, token: String, hosts: [String]? = nil, role: String? = nil, peer: String? = nil) {
        self.port = port; self.token = token; self.hosts = hosts; self.role = role; self.peer = peer
    }

    public var connects: Bool { role == "connect" }

    public static var defaultURL: URL {
        #if os(iOS)   // the iPhone companion (beta.10): the folder the app shares with its share sheet, else the app's own
        SharedHome.supportDir.appendingPathComponent("config.json")
        #else
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Lan-Line/config.json")
        #endif
    }

    public static func load(from url: URL = defaultURL) throws -> LanLineConfig {
        try JSONDecoder().decode(LanLineConfig.self, from: Data(contentsOf: url))
    }

    /// Write atomically with 0600 from creation (the token is a secret).
    public func save(to url: URL = defaultURL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try SecretFile.write(try enc.encode(self), to: url)
    }

    public static var downloadsDir: URL {
        #if os(iOS)   // Documents/Lan-Line: shown in the Files app under "On My iPhone › Lan-Line"
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Lan-Line")
        #else
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Lan-Line")
        #endif
    }
}

public enum Secrets {
    /// Constant-time comparison: the time taken depends only on the lengths, never on where the bytes differ.
    public static func equal(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff = UInt64(x.count ^ y.count)
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0
            diff |= UInt64(p ^ q)
        }
        return diff == 0
    }

    /// 32 random bytes as 64 hex characters.
    public static func newToken() -> String {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.hex
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}

public enum Hashing {
    public static func sha256Hex(_ d: Data) -> String { Data(SHA256.hash(data: d)).hex }
    /// A file's SHA-256, read in 1 MiB pieces (installers are tens of MB).
    public static func sha256Hex(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url); defer { try? h.close() }
        var hasher = SHA256()
        while let d = try h.read(upToCount: 1 << 20), !d.isEmpty { hasher.update(data: d) }
        return Data(hasher.finalize()).hex
    }
    /// SHA-256 of a file, read in 1 MiB pieces so big files are never held in memory.
    public static func sha256(of url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while let chunk = try h.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return Data(hasher.finalize()).hex
    }
}

/// Files that hold pairing secrets: written to a temporary file that is owner-only (0600) from the moment it exists,
/// then renamed over the old one, so the secret is never readable by others, not even briefly.
enum SecretFile {
    static func write(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        let fd = Darwin.open(tmp.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        var closed = false
        do {
            try data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var written = 0
                while written < raw.count {
                    let n = Darwin.write(fd, base + written, raw.count - written)
                    if n < 0 {
                        if errno == EINTR { continue }
                        throw POSIXError(.init(rawValue: errno) ?? .EIO)
                    }
                    written += n
                }
            }
            _ = Darwin.fsync(fd)
            Darwin.close(fd)
            closed = true
            if Darwin.rename(tmp.path, url.path) != 0 {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
        } catch {
            if !closed { Darwin.close(fd) }
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }
}
