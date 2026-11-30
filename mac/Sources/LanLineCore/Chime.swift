import Foundation

/// Lan-Line's small sounds, made in code so both apps sound the same and ship no audio files. 16-bit mono PCM
/// WAV, 44.1 kHz. `arrive` (two soft notes rising, A5 → E6) and `sent` (one short quiet tick) came in beta.10;
/// the other arrival sounds you can pick in Settings came in beta.12 (`ArrivalSound`).
/// The same recipe as `Chime` in LanLine.Core; the tests pin the length, the bytes and the loudness.
public enum Chime {
    public enum Kind: Sendable, CaseIterable { case arrive, sent, bell, drop, ping, pop, glow }
    public static let sampleRate = 44_100

    /// Times in whole milliseconds, so both platforms get exactly the same number of samples.
    struct Note { let hz: Double; let startMs: Int; let lengthMs: Int; let level: Double }

    static func notes(_ k: Kind) -> [Note] {
        switch k {
        case .arrive: return [Note(hz: 880, startMs: 0, lengthMs: 160, level: 0.32), Note(hz: 1318.51, startMs: 85, lengthMs: 340, level: 0.30)]
        case .sent: return [Note(hz: 1567.98, startMs: 0, lengthMs: 70, level: 0.12)]
        // beta.12: one bell note (C6) with a quiet fifth ringing over it
        case .bell: return [Note(hz: 1046.50, startMs: 0, lengthMs: 620, level: 0.30), Note(hz: 1567.98, startMs: 0, lengthMs: 380, level: 0.10)]
        // two notes falling (E6 → B5)
        case .drop: return [Note(hz: 1318.51, startMs: 0, lengthMs: 150, level: 0.30), Note(hz: 987.77, startMs: 90, lengthMs: 330, level: 0.30)]
        // one bright, short note (B6)
        case .ping: return [Note(hz: 1975.53, startMs: 0, lengthMs: 240, level: 0.30)]
        // two quick low notes (E5 → B5)
        case .pop: return [Note(hz: 659.25, startMs: 0, lengthMs: 70, level: 0.34), Note(hz: 987.77, startMs: 60, lengthMs: 110, level: 0.30)]
        // a soft C major arpeggio (C5, E5, G5)
        case .glow: return [Note(hz: 523.25, startMs: 0, lengthMs: 300, level: 0.24), Note(hz: 659.25, startMs: 90, lengthMs: 300, level: 0.24),
                            Note(hz: 783.99, startMs: 180, lengthMs: 400, level: 0.26)]
        }
    }

    /// The samples, in order: each note is a sine with a 4 ms fade-in and an exponential fade-out, plus a quiet
    /// octave above for warmth; notes overlap and add.
    public static func samples(_ k: Kind) -> [Int16] {
        let ns = notes(k)
        let endMs = ns.map { $0.startMs + $0.lengthMs }.max() ?? 0
        let count = endMs * sampleRate / 1000
        var out = [Int16](repeating: 0, count: count)
        for i in 0..<count {
            var v = 0.0
            for n in ns {
                let first = n.startMs * sampleRate / 1000, last = (n.startMs + n.lengthMs) * sampleRate / 1000
                guard i >= first, i < last else { continue }
                let u = Double(i - first) / Double(sampleRate), len = Double(n.lengthMs) / 1000
                let attack = min(1, u / 0.004)
                let decay = exp(-u * 5.0 / len)
                v += n.level * attack * decay * (sin(2 * .pi * n.hz * u) + 0.18 * sin(4 * .pi * n.hz * u))
            }
            out[i] = Int16(max(-1, min(1, v)) * 32_000)
        }
        return out
    }

    /// A complete WAV file.
    public static func wav(_ k: Kind) -> Data {
        let s = samples(k)
        var d = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        let bytes = UInt32(s.count * 2)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
        d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate * 2)); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(bytes)
        for v in s { u16(UInt16(bitPattern: v)) }
        return d
    }
}

/// The sound for new items, picked in Settings (beta.12). Per computer; not synced between paired computers.
/// The same ids, names and sounds as `ArrivalSound` in LanLine.Core.
public enum ArrivalSound: String, Sendable, CaseIterable {
    case chime, bell, drop, ping, pop, glow, none

    /// The sound before the setting existed.
    public static let standard = ArrivalSound.chime

    /// A saved id back to a sound; anything unknown (a newer app's choice, a hand edit) is the standard one.
    public static func from(_ id: String?) -> ArrivalSound { id.flatMap(ArrivalSound.init(rawValue:)) ?? .standard }

    public var title: String {
        switch self {
        case .chime: return "Chime"
        case .bell: return "Bell"
        case .drop: return "Drop"
        case .ping: return "Ping"
        case .pop: return "Pop"
        case .glow: return "Glow"
        case .none: return "None"
        }
    }

    public var kind: Chime.Kind? {
        switch self {
        case .chime: return .arrive
        case .bell: return .bell
        case .drop: return .drop
        case .ping: return .ping
        case .pop: return .pop
        case .glow: return .glow
        case .none: return nil
        }
    }

    /// The file the Mac app ships for it in Contents/Resources, so a system notification can play the same sound.
    public var fileName: String? { kind == nil ? nil : "lanline-\(rawValue).wav" }

    /// What a notification banner plays: this sound's file, or nothing (sounds off, or None).
    public func bannerFile(soundsOn: Bool) -> String? { soundsOn ? fileName : nil }
}

/// When the app plays a sound (beta.10). Pure: the apps ask, then play.
public struct SoundGate: Sendable {
    public private(set) var lastArrive: Date?
    public init() {}
    /// Bursts get one chime: at most one per this many seconds.
    public static let gap: TimeInterval = 1.5

    /// Something arrived. A notification plays its own sound, so only chime when none is shown.
    public mutating func arrive(soundsOn: Bool, notificationShown: Bool, at now: Date) -> Bool {
        guard soundsOn, !notificationShown else { return false }
        if let l = lastArrive, now.timeIntervalSince(l) < Self.gap { return false }
        lastArrive = now
        return true
    }
}
