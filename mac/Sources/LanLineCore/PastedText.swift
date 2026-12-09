import Foundation

/// Long text shown as a compact card (beta.14, like a "Pasted text" chip): pasting a long text into the message box
/// puts a card above it instead of filling the box, and long texts in the feed show a few lines with "Show all".
/// Nothing changes on the wire: it is still one `text` item. Same rule and labels as PastedText.cs (tests pin both).
public enum PastedText {
    /// A text this long (characters) or with this many lines becomes a card.
    public static let minChars = 1_500
    public static let minLines = 25
    /// The card's preview: the first lines, each cut short.
    public static let previewLines = 6
    public static let previewLineChars = 200

    public struct Summary: Equatable, Sendable {
        public let lines: Int
        public let chars: Int
        public let bytes: Int
        /// The first non-empty lines, each at most `previewLineChars` (cut with "…").
        public let preview: String
        /// Mostly code (indented lines, lines ending in ; { } or )): shown in a monospaced font.
        public let looksLikeCode: Bool
        /// "214 lines · 9.8 KB"
        public var label: String { "\(PastedText.count(lines, "line")) · \(PastedText.size(bytes))" }
    }

    public static func isLong(_ s: String) -> Bool { s.count >= minChars || lineCount(s) >= minLines }

    public static func summary(_ s: String) -> Summary {
        let all = lines(s)
        var shown: [String] = []
        for l in all.drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            if shown.count == previewLines { break }
            shown.append(l.count > previewLineChars ? String(l.prefix(previewLineChars)) + "…" : l)
        }
        while let last = shown.last, last.trimmingCharacters(in: .whitespaces).isEmpty { shown.removeLast() }
        return Summary(lines: all.count, chars: s.count, bytes: s.utf8.count, preview: shown.joined(separator: "\n"),
                       looksLikeCode: looksLikeCode(all))
    }

    /// Lines as a reader counts them: a final line break doesn't start another line; "\r\n" is one break.
    static func lines(_ s: String) -> [String] {
        let t = s.replacingOccurrences(of: "\r\n", with: "\n")
        var parts = t.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if parts.count > 1, parts.last == "" { parts.removeLast() }
        return t.isEmpty ? [] : parts
    }

    static func lineCount(_ s: String) -> Int { lines(s).count }

    static func looksLikeCode(_ lines: [String]) -> Bool {
        let body = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard body.count >= 3 else { return false }
        let codey = body.filter { l in
            let t = l.trimmingCharacters(in: .whitespaces)
            return l.hasPrefix("    ") || l.hasPrefix("\t") || [";", "{", "}", ")", "{}"].contains { t.hasSuffix($0) }
        }.count
        return codey * 10 >= body.count * 4   // 40 % or more
    }

    /// "1 line", "1,204 lines"
    static func count(_ n: Int, _ word: String) -> String { "\(grouped(n)) \(word)\(n == 1 ? "" : "s")" }

    /// Decimal units like the file cards: "820 bytes", "9.8 KB", "1.2 MB".
    static func size(_ b: Int) -> String {
        if b < 1_000 { return "\(b) byte\(b == 1 ? "" : "s")" }
        if b < 1_000_000 { return oneDecimal(Double(b) / 1_000) + " KB" }
        return oneDecimal(Double(b) / 1_000_000) + " MB"
    }

    private static func oneDecimal(_ x: Double) -> String {
        let tenths = Int((x * 10).rounded())
        return "\(grouped(tenths / 10)).\(tenths % 10)"
    }

    private static func grouped(_ n: Int) -> String {
        let s = String(n)
        var out = ""
        for (i, c) in s.reversed().enumerated() { if i > 0, i % 3 == 0 { out.append(",") }; out.append(c) }
        return String(out.reversed())
    }
}
