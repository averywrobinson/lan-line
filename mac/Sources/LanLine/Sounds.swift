import AppKit
import SwiftUI
import LanLineCore

/// The sounds (beta.10; the arrival sound is picked in Settings since beta.12), made by `Chime` and played through
/// NSSound, so they follow the system output volume.
@MainActor
final class Sounds {
    private var cache: [Chime.Kind: NSSound] = [:]
    private var gate = SoundGate()

    private func sound(_ k: Chime.Kind) -> NSSound? {
        if let s = cache[k] { return s }
        let s = NSSound(data: Chime.wav(k))
        cache[k] = s
        return s
    }

    func arrived(_ choice: ArrivalSound, soundsOn: Bool, notificationShown: Bool) {
        guard let k = choice.kind else { return }   // None
        if gate.arrive(soundsOn: soundsOn, notificationShown: notificationShown, at: Date()) { play(sound(k)) }
    }

    func sentTick(soundsOn: Bool) { if soundsOn { play(sound(.sent)) } }

    /// Settings' ▶: plays the choice even with Play sounds off (the user asked to hear it).
    func preview(_ choice: ArrivalSound) {
        cache.values.forEach { if $0.isPlaying { $0.stop() } }
        if let k = choice.kind { play(sound(k)) }
    }

    /// `--write-sounds DIR` (build-app.sh): the arrival sounds as files in the app's Resources, so a system
    /// notification can play the chosen one (`UNNotificationSound(named:)` looks in the app bundle).
    nonisolated static func write(to dir: URL) throws {
        for s in ArrivalSound.allCases {
            guard let k = s.kind, let name = s.fileName else { continue }
            try Chime.wav(k).write(to: dir.appendingPathComponent(name))
        }
    }

    private func play(_ s: NSSound?) {
        guard let s else { return }
        if s.isPlaying { s.stop() }
        s.play()
    }
}

/// Motion follows System Settings → Accessibility → Display → Reduce motion.
enum Motion {
    @MainActor static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// New items rise into place.
    static let arrive = Animation.spring(response: 0.38, dampingFraction: 0.82)
}

/// The status dot breathes slowly while Lan-Line is reconnecting (still while connected, and with Reduce motion).
struct StatusDot: View {
    let connected: Bool
    let busy: Bool
    let color: Color
    @State private var dim = false
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .shadow(color: connected ? color.opacity(0.6) : .clear, radius: 3)
            .opacity(busy && dim ? 0.35 : 1)
            .onAppear { start() }
            .onChange(of: busy) { _ in start() }
    }

    private func start() {
        guard busy, !Motion.reduced else { dim = false; return }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { dim = true }
    }
}
