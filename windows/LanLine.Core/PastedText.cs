using System.Globalization;

namespace LanLine.Core;

/// <summary>
/// Long text shown as a compact card (beta.14, like a "Pasted text" chip): pasting a long text into the message box puts a
/// card above it instead of filling the box, and long texts in the feed show a few lines with "Show all". Nothing changes on
/// the wire: it is still one text item. Same rule and labels as PastedText.swift (tests pin both).
/// </summary>
public static class PastedText
{
    /// <summary>A text this long (characters) or with this many lines becomes a card.</summary>
    public const int MinChars = 1_500, MinLines = 25;
    /// <summary>The card's preview: the first lines, each cut short.</summary>
    public const int PreviewLines = 6, PreviewLineChars = 200;

    public sealed record Summary(int Lines, int Chars, int Bytes, string Preview, bool LooksLikeCode)
    {
        /// <summary>"214 lines · 9.8 KB"</summary>
        public string Label => $"{Count(Lines, "line")} · {Size(Bytes)}";
    }

    public static bool IsLong(string s) => s.Length >= MinChars || Lines(s).Count >= MinLines;

    public static Summary Summarize(string s)
    {
        var all = Lines(s);
        var shown = new List<string>();
        foreach (var l in all.SkipWhile(x => x.Trim().Length == 0))
        {
            if (shown.Count == PreviewLines) break;
            shown.Add(l.Length > PreviewLineChars ? l[..PreviewLineChars] + "…" : l);
        }
        while (shown.Count > 0 && shown[^1].Trim().Length == 0) shown.RemoveAt(shown.Count - 1);
        return new Summary(all.Count, s.Length, System.Text.Encoding.UTF8.GetByteCount(s), string.Join("\n", shown), LooksLikeCode(all));
    }

    /// <summary>Lines as a reader counts them: a final line break doesn't start another line; "\r\n" is one break.</summary>
    public static List<string> Lines(string s)
    {
        if (s.Length == 0) return [];
        var parts = s.Replace("\r\n", "\n").Split('\n').ToList();
        if (parts.Count > 1 && parts[^1] == "") parts.RemoveAt(parts.Count - 1);
        return parts;
    }

    static bool LooksLikeCode(List<string> lines)
    {
        var body = lines.Where(l => l.Trim().Length > 0).ToList();
        if (body.Count < 3) return false;
        var codey = body.Count(l =>
        {
            var t = l.Trim();
            return l.StartsWith("    ") || l.StartsWith('\t') || t.EndsWith(';') || t.EndsWith('{') || t.EndsWith('}') || t.EndsWith(')');
        });
        return codey * 10 >= body.Count * 4;   // 40 % or more
    }

    /// <summary>"1 line", "1,204 lines"</summary>
    public static string Count(int n, string word) => $"{n.ToString("N0", CultureInfo.InvariantCulture)} {word}{(n == 1 ? "" : "s")}";

    /// <summary>Decimal units like the file cards: "820 bytes", "9.8 KB", "1.2 MB".</summary>
    public static string Size(long b) =>
        b < 1_000 ? $"{b} byte{(b == 1 ? "" : "s")}"
        : b < 1_000_000 ? OneDecimal(b / 1_000.0) + " KB"
        : OneDecimal(b / 1_000_000.0) + " MB";

    static string OneDecimal(double x)
    {
        var tenths = (long)Math.Round(x * 10, MidpointRounding.AwayFromZero);
        return $"{(tenths / 10).ToString("N0", CultureInfo.InvariantCulture)}.{tenths % 10}";
    }
}
