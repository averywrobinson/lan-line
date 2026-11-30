import XCTest
import CryptoKit
@testable import LanLineCore

/// The sound for new items, picked in Settings (beta.12). The PC runs the same cases ("arrival sounds").
final class ArrivalSoundTests: XCTestCase {
    /// Sample counts and SHA-256 of each WAV; the Windows test pins the same values (byte-identical sounds).
    static let pinned: [ArrivalSound: (samples: Int, sha: String)] = [
        .chime: (18_742, "cb7ee53dac2a1d3b409a8dc5be032dd6a230b818ab13093fdd13ae14ae38ae9d"),
        .bell: (27_342, "1e83c30df966c1e736c490ab5467d222ff57220cd44559f40ecda5f3e6fb0996"),
        .drop: (18_522, "f35400782e58d0fec6c8517e879b740ad73cc4e3da92ef215f365a28f6b25763"),
        .ping: (10_584, "f5c1047f071a28d8045b391ef0ed0114939dd985a7e38d7bccde37118200eb7b"),
        .pop: (7_497, "872bcf010c6e7f032bd5344d423891b0fa61d7ceaa9eaf7ca67772402ae8090d"),
        .glow: (25_578, "7bfa6c10fab6151990522c76bbabc4c94cfff977d762758a653210442408345b"),
    ]

    func testEverySoundIsAShortSoftWav() {
        var seen = Set<Data>()
        for s in ArrivalSound.allCases where s != .none {
            let k = s.kind!, w = Chime.wav(k), smp = Chime.samples(k)
            XCTAssertEqual(String(decoding: w.prefix(4), as: UTF8.self), "RIFF", s.title)
            XCTAssertEqual(w.count, 44 + smp.count * 2, s.title)
            XCTAssertLessThanOrEqual(smp.count, Chime.sampleRate * 7 / 10, "\(s.title) is under 0.7 s")
            let peak = smp.map { abs(Int($0)) }.max()!
            XCTAssertTrue((8_000...16_000).contains(peak), "\(s.title): soft, never clipping: \(peak)")
            XCTAssertEqual(smp.first, 0, "\(s.title) starts silent")
            XCTAssertLessThan(abs(Int(smp.last!)), 300, "\(s.title) ends faded out")
            XCTAssertTrue(seen.insert(w).inserted, "\(s.title) sounds different from the others")
            if let p = Self.pinned[s] {
                XCTAssertEqual(smp.count, p.samples, s.title)
                XCTAssertEqual(Data(SHA256.hash(data: w)).hex, p.sha, "\(s.title) byte-identical with Windows")
            }
        }
        XCTAssertEqual(Chime.wav(ArrivalSound.chime.kind!), Chime.wav(.arrive), "Chime is the sound from before the setting")
    }

    func testIdsNamesAndFallback() {
        XCTAssertEqual(ArrivalSound.allCases.map(\.rawValue), ["chime", "bell", "drop", "ping", "pop", "glow", "none"])
        XCTAssertEqual(ArrivalSound.allCases.map(\.title), ["Chime", "Bell", "Drop", "Ping", "Pop", "Glow", "None"])
        XCTAssertEqual(ArrivalSound.from(nil), .chime)
        XCTAssertEqual(ArrivalSound.from("glow"), .glow)
        XCTAssertEqual(ArrivalSound.from("trumpet"), .chime, "an unknown id (a newer app's choice) plays the standard sound")
        XCTAssertNil(ArrivalSound.none.kind)
        XCTAssertNil(ArrivalSound.none.fileName)
        XCTAssertEqual(ArrivalSound.bell.fileName, "lanline-bell.wav")
    }

    func testBannerPlaysTheSameSoundOrNone() {
        XCTAssertEqual(ArrivalSound.drop.bannerFile(soundsOn: true), "lanline-drop.wav")
        XCTAssertNil(ArrivalSound.drop.bannerFile(soundsOn: false), "Play sounds off: silent banner")
        XCTAssertNil(ArrivalSound.none.bannerFile(soundsOn: true), "None: silent banner")
    }

    func testSettingDefaultsAndRoundTrips() throws {
        XCTAssertNil(StorageSettings().arrivalSound)
        XCTAssertEqual(StorageSettings().arrivalSoundValue, .chime)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("settings.json")
        var s = StorageSettings()
        s.arrivalSound = ArrivalSound.ping.rawValue
        try s.save(to: url)
        XCTAssertEqual(StorageSettings.load(from: url).arrivalSoundValue, .ping)
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("\"arrivalSound\" : \"ping\""), "same key as Windows")
    }
}
