import SwiftUI
import AppKit
import UniformTypeIdentifiers
import LanLineCore

/// A long text pasted into the message box (beta.14): a card above the box with its size instead of a wall of text.
/// Click it to read the whole text; × takes it back out. Send sends it as one text, like typing it.
struct PastedChip: View {
    let text: String
    let remove: () -> Void
    @State private var showing = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Palette.of(scheme)
        let s = PastedText.summary(text)
        HStack(spacing: 7) {
            Button { showing.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.plaintext").font(.system(size: fs(12)))
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Pasted text").font(.system(size: fs(11), weight: .medium))
                        Text(s.label).font(.system(size: fs(10)).monospacedDigit()).foregroundStyle(p.textSecondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show the pasted text")
            .popover(isPresented: $showing, arrowEdge: .top) {
                LongTextPreview(text: text, code: s.looksLikeCode).frame(width: 440, height: 340)
            }
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: fs(8), weight: .bold)) }
                .buttonStyle(.plain).help("Don't send this").accessibilityLabel("Remove pasted text")
        }
        .foregroundStyle(p.text)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.cardFill)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(p.cardStroke, lineWidth: 1)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Pasted text, \(s.label)")
    }
}

/// The whole text, scrollable and selectable, with Copy and Save.
struct LongTextPreview: View {
    let text: String
    let code: Bool
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                Text(LongText.shown(text))
                    .font(LongText.font(code: code))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
            }
            Divider()
            HStack {
                Spacer()
                Button("Copy") { Clip.copy(text: text) }
                Button("Save…") { LongText.save(text) }
            }
            .padding(10)
        }
    }
}

enum LongText {
    /// Drawing megabytes of text in one view is slow; past this much, Copy and Save have the rest.
    static let shownLimit = 200_000

    static func shown(_ t: String) -> String {
        t.count > shownLimit ? String(t.prefix(shownLimit)) + "\n\n… (the rest is in Copy and Save)" : t
    }

    static func font(code: Bool) -> Font { code ? .system(size: fs(12), design: .monospaced) : .system(size: fs(12.5)) }

    /// Save as a .txt file; a failure says why (never a silent no-op).
    @MainActor static func save(_ text: String, name: String = "Pasted text.txt") {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let u = panel.url else { return }
        do { try text.write(to: u, atomically: true, encoding: .utf8) }
        catch { NSAlert(error: error).runModal() }
    }
}
