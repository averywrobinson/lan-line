namespace LanLine.Core;

/// <summary>
/// The "Jump to bottom" button (beta.15, Avery 2026-12-08): it shows once the feed is scrolled up by more than half the
/// visible feed (at least 200 points), and a click goes to the newest messages. While it shows, new incoming items don't
/// pull the feed down: the button counts them instead. Same rule and words as JumpToBottom.swift.
/// </summary>
public static class JumpToBottom
{
    public const double MinDistance = 200;

    /// <summary>distance: how far the end of the feed is below the bottom of what's visible; visible: the feed's visible height.</summary>
    public static bool Shows(double distance, double visible) => distance > Math.Max(MinDistance, visible / 2);

    public static string Label(int newCount) => newCount > 0 ? $"Jump to bottom · {newCount} new" : "Jump to bottom";

    public enum Arrival { Scroll, Count, Stay }

    /// <summary>A new last row. incoming: true for something received, false for something this computer sent, null for a
    /// note. At the bottom everything scrolls into view; scrolled up, your own sends still go to the bottom, received items
    /// are counted on the button, and notes leave the feed where it is.</summary>
    public static Arrival OnArrival(bool away, bool? incoming) =>
        !away ? Arrival.Scroll : incoming switch { false => Arrival.Scroll, true => Arrival.Count, null => Arrival.Stay };
}
