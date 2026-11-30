import Foundation

/// The iPhone share sheet's suggestions row (beta.12): each paired computer appears there next to AirDrop and
/// Messages contacts, so tapping it sends straight to that computer. The app tells iOS about a computer each time
/// it sends to it (an INSendMessageIntent donation); iOS ranks the row by use. These are the rules; the app does
/// the donating and the share sheet reads the choice back.
public enum ShareSuggestions {
    /// A partner can appear only under its real device id: the placeholder ids used while pairing ("pairing-…") or
    /// from an old single pairing ("legacy…") change once the computer says who it is.
    public static func eligible(_ id: String) -> Bool {
        !id.isEmpty && !id.hasPrefix("pairing-") && !id.hasPrefix("legacy")
    }

    /// Who a send should be donated for: one computer, or each paired one when it went to everyone.
    public static func recipients(sentTo target: String?, partners: [Partner]) -> [Partner] {
        let all = partners.filter { eligible($0.id) }
        guard let t = target else { return all }
        return all.filter { $0.id == t }
    }

    /// The share sheet was opened from a suggestion: the computer it names, if it is still paired. nil = ask as
    /// usual (forgotten since, or not a Lan-Line suggestion).
    public static func target(conversationID: String?, partnerIDs: [String]) -> String? {
        guard let c = conversationID, eligible(c), partnerIDs.contains(c) else { return nil }
        return c
    }

    /// The SF Symbol for the computer's picture in the row. Partners don't say what they are, so the name decides:
    /// a MacBook gets a laptop, any other Mac a desktop, everything else a PC.
    public static func symbol(forName name: String) -> String {
        let n = name.lowercased()
        if n.contains("macbook") { return "laptopcomputer" }
        if n.contains("imac") || n.contains("mac mini") || n.contains("mac studio") || n.contains("mac pro") || n.range(of: #"\bmac\b"#, options: .regularExpression) != nil {
            return "desktopcomputer"
        }
        return "pc"
    }
}
