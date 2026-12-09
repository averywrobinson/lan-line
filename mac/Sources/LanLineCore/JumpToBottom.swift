import Foundation

/// The "Jump to bottom" button (beta.15, Avery 2026-12-08): it shows once the feed is scrolled up by more than half
/// the visible feed (at least 200 points), and a click goes to the newest messages. While it shows, new incoming
/// items don't pull the feed down: the button counts them instead. Same rule and words as JumpToBottom.cs.
public enum JumpToBottom {
    public static let minDistance: Double = 200

    /// `distance`: how far the end of the feed is below the bottom of what's visible. `visible`: the feed's visible height.
    public static func shows(distance: Double, visible: Double) -> Bool { distance > max(minDistance, visible / 2) }

    public static func label(newCount: Int) -> String { newCount > 0 ? "Jump to bottom · \(newCount) new" : "Jump to bottom" }

    public enum Arrival: Equatable, Sendable { case scroll, count, stay }

    /// A new last row. `incoming`: true for something received, false for something this device sent, nil for a note.
    /// At the bottom everything scrolls into view; scrolled up, your own sends still go to the bottom, received
    /// items are counted on the button, and notes leave the feed where it is.
    public static func arrival(away: Bool, incoming: Bool?) -> Arrival {
        guard away else { return .scroll }
        switch incoming {
        case .some(false): return .scroll
        case .some(true): return .count
        case .none: return .stay
        }
    }

    /// Several new rows in one update (two items can land together): scroll if any of them would, and count every
    /// received one. `incoming` lists the new rows, oldest first, as `arrival` takes them.
    public static func arrivals(away: Bool, incoming: [Bool?]) -> (scroll: Bool, count: Int) {
        let each = incoming.map { arrival(away: away, incoming: $0) }
        let scroll = each.contains(.scroll)
        return (scroll, scroll ? 0 : each.filter { $0 == .count }.count)
    }

    /// The rows after `previousLast` in `ids` (all of them when it's gone: the feed was replaced or trimmed).
    public static func newRows<ID: Equatable>(_ ids: [ID], after previousLast: ID?) -> ArraySlice<ID> {
        guard let previousLast, let i = ids.lastIndex(of: previousLast) else { return ids[...] }
        return ids[(i + 1)...]
    }
}
