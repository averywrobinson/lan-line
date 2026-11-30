namespace LanLine.Core;

/// <summary>
/// Finding a partner that moved, with Bonjour (beta.12). The same rules as Bonjour in LanLineCore: a computer that
/// waits for partners advertises "_lanline._tcp" on its port, so an iPhone (which can't send the UDP probe) finds it
/// on a new network. The TXT record holds only what the UDP answer already gives anyone: this device id, the pair
/// ids of the partners that dial it (a hash of each pairing's secret, never the secret) and this computer's .local
/// name. A forged advert can at most make a partner dial the wrong place, where the handshake fails (wrong secret).
/// </summary>
public static class Bonjour
{
    public const string ServiceType = "_lanline._tcp";

    public static Dictionary<string, string> Txt(string device, IEnumerable<string> pairIds, string? host)
    {
        var t = new Dictionary<string, string> { ["v"] = "1", ["dev"] = device };
        var pairs = pairIds.Where(IsPairId).Take(DeviceConfig.MaxPartners + 1).ToArray();
        if (pairs.Length > 0) t["pairs"] = string.Join(",", pairs);
        if (host != null && Session.IsLocalHostName(host)) t["host"] = host;
        return t;
    }

    /// <summary>An advert back to found computers, one per pair id (like the UDP answers); none without a .local host.</summary>
    public static List<DiscoveredPeer> Peers(string name, IReadOnlyDictionary<string, string> txt, int port)
    {
        if (txt.GetValueOrDefault("v") != "1" || txt.GetValueOrDefault("host") is not { } host || !Session.IsLocalHostName(host) || port <= 0) return [];
        var dev = txt.GetValueOrDefault("dev") is { } d && Session.IsDeviceId(d) ? d : null;
        var pairs = (txt.GetValueOrDefault("pairs") ?? "").Split(',', StringSplitOptions.RemoveEmptyEntries).Where(IsPairId).Take(DeviceConfig.MaxPartners + 1).ToArray();
        if (dev == null && pairs.Length == 0) return [];
        var n = name.Length > 64 ? name[..64] : name;
        if (pairs.Length == 0) return [new DiscoveredPeer(n, host, port, "", dev)];
        return [.. pairs.Select(p => new DiscoveredPeer(n, host, port, p, dev))];
    }

    /// <summary>The addresses given to partners and put in a pairing link: three IPv4 addresses, then the .local name
    /// (so it stays within the link's four), then the rest.</summary>
    public static string[] Addresses(IEnumerable<string> ips, string? host)
    {
        var a = ips.ToArray();
        if (host == null || !Session.IsLocalHostName(host) || a.Contains(host)) return a;
        return [.. a.Take(3), host, .. a.Skip(3)];
    }

    /// <summary>This PC's .local name ("STUDIO-PC.local"), which Windows answers over mDNS; null when the computer name
    /// isn't a valid host label.</summary>
    public static string? LocalHostName()
    {
        var h = Environment.MachineName + ".local";
        return Session.IsLocalHostName(h) ? h : null;
    }

    internal static bool IsPairId(string s) => s.Length is >= 1 and <= 16 && s.All(Uri.IsHexDigit);
}
