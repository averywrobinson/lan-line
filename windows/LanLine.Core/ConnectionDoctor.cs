using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace LanLine.Core;

/// <summary>
/// Why a paired computer can't be reached, in plain words (beta.14). Each app gathers facts (its network, a VPN, the
/// PC's network category, what discovery saw, how the last dial ended); this turns them into at most one diagnosis.
/// Nothing is checked over the internet. Isolation and firewalls are inferred from silence, so those messages say "may".
/// Same rules and words as ConnectionDoctor.swift (tests pin both).
/// </summary>
public static class ConnectionDoctor
{
    /// <summary>A partner must be unreachable this long before anything is said.</summary>
    public static readonly TimeSpan After = TimeSpan.FromSeconds(30);

    public enum Dial { Refused, TimedOut, NoRoute, NoName, Other }

    public static Dial? Classify(string status)
    {
        var s = status.ToLowerInvariant();
        if (s.StartsWith("dialing ") || s.Length == 0) return null;
        if (s.Contains("refused")) return Dial.Refused;
        if (s.Contains("timeout") || s.Contains("timed out")) return Dial.TimedOut;
        if (s.Contains("no route") || s.Contains("unreachable network") || s.Contains("network is unreachable") || s.Contains("host is down")) return Dial.NoRoute;
        if (s.Contains("nodename nor servname") || s.Contains("no such host") || s.Contains("not known") || s.Contains("name or service")) return Dial.NoName;
        if (s.Contains("unreachable")) return Dial.Other;
        return null;
    }

    public sealed record Interface(string Name, string Addr, int Prefix)
    {
        static readonly string[] Tunnels = ["utun", "ipsec", "ppp", "tun", "tap", "wg", "tailscale", "wireguard", "zerotier", "nordlynx"];
        /// <summary>A tunnel (VPN) rather than Wi-Fi or Ethernet.</summary>
        public bool IsTunnel => Tunnels.Any(t => Name.StartsWith(t, StringComparison.OrdinalIgnoreCase)) || IsCgnat(Addr);
    }

    public sealed record Partner(string Name, string[] Addresses, bool Dials, bool Seen, Dial? LastDial, TimeSpan DownFor)
    {
        public bool Equals(Partner? o) => o != null && Name == o.Name && Addresses.SequenceEqual(o.Addresses) && Dials == o.Dials
            && Seen == o.Seen && LastDial == o.LastDial && DownFor == o.DownFor;
        public override int GetHashCode() => HashCode.Combine(Name, Dials, Seen, LastDial, DownFor);
    }

    public sealed record Facts(string Device, IReadOnlyList<Interface> Interfaces, IReadOnlyList<Partner> Partners)
    {
        /// <summary>iPhone: the Local Network permission is off.</summary>
        public bool LocalNetworkDenied { get; init; }
        /// <summary>Windows: this computer's network is set to Public.</summary>
        public bool PublicNetwork { get; init; }
    }

    public enum Action { OpenLocalNetworkSettings, OpenNetworkSettings }
    public enum Problem { Offline, LocalNetworkDenied, PublicNetwork, NotAnswering, NotRunning, DifferentNetwork, Vpn, Unreachable }

    /// <summary>Key: shown once per problem and network; dismissing it hides it until either changes.</summary>
    public sealed record Diagnosis(Problem Problem, string Message, Action? Action, string Key);

    static string Raw(Problem p) => p switch
    {
        Problem.Offline => "offline", Problem.LocalNetworkDenied => "localNetworkDenied", Problem.PublicNetwork => "publicNetwork",
        Problem.NotAnswering => "notAnswering", Problem.NotRunning => "notRunning", Problem.DifferentNetwork => "differentNetwork",
        Problem.Vpn => "vpn", _ => "unreachable",
    };

    public static Diagnosis? Diagnose(Facts f)
    {
        var p = f.Partners.Where(x => x.DownFor >= After).OrderByDescending(x => x.DownFor).FirstOrDefault();
        if (p == null) return null;
        var lan = f.Interfaces.Where(i => !i.IsTunnel).ToList();
        var net = string.Join(",", lan.Select(i => $"{SubnetLabel(i.Addr)}/{i.Prefix}").OrderBy(x => x, StringComparer.Ordinal));
        Diagnosis Make(Problem problem, string message, Action? action = null) => new(problem, message, action, $"{Raw(problem)}|{net}");
        var me = $"This {f.Device}";
        if (lan.Count == 0 && f.Interfaces.Count == 0)
            return Make(Problem.Offline, $"{me} isn't connected to a network, so it can't reach {p.Name}.", Action.OpenNetworkSettings);
        if (f.LocalNetworkDenied)
            return Make(Problem.LocalNetworkDenied, "Lan-Line isn't allowed to find devices on your network. Turn on Local Network for Lan-Line in Settings.", Action.OpenLocalNetworkSettings);
        if (f.PublicNetwork)
            return Make(Problem.PublicNetwork, "This network is set to Public, so Windows blocks Lan-Line. Set it to Private in network settings.", Action.OpenNetworkSettings);
        if (p.Seen)
            return p.LastDial == Dial.Refused
                ? Make(Problem.NotRunning, $"{p.Name} is on this network, but Lan-Line isn't open there.")
                : Make(Problem.NotAnswering, $"{p.Name} is on this network but isn't answering. Its firewall may be blocking Lan-Line.");
        if (p.Dials && p.LastDial == Dial.Refused)
            return Make(Problem.NotRunning, $"{p.Name} answered, but Lan-Line isn't open there.");
        var theirs = p.Addresses.Where(a => V4(a) != null).ToList();
        if (lan.Count > 0 && theirs.Count > 0 && !theirs.Any(a => lan.Any(i => SameSubnet(a, i))))
            return Make(Problem.DifferentNetwork, $"{me} is on {SubnetLabel(lan[0].Addr)}, but {p.Name} was last seen on {SubnetLabel(theirs[0])}. They may be on different networks.");
        if (VpnName(f.Interfaces) is { } v)
            return Make(Problem.Vpn, $"{v} is on. If it sends all traffic through it, devices on this network can't be reached. Turn it off or allow local network access, then try again.");
        if (!p.Dials) return null;   // it dials this one: nothing more this side can tell
        return Make(Problem.Unreachable, $"Can't reach {p.Name}. Check that it's on and Lan-Line is open. If it is, this network may keep devices apart (guest networks often do); use your main network.");
    }

    /// <summary>"Tailscale" for its 100.64/10 address, else "A VPN"; null when no tunnel has an IPv4 address.</summary>
    public static string? VpnName(IReadOnlyList<Interface> interfaces)
    {
        var t = interfaces.Where(i => i.IsTunnel).ToList();
        if (t.Count == 0) return null;
        return t.Any(i => IsCgnat(i.Addr) || i.Name.StartsWith("tailscale", StringComparison.OrdinalIgnoreCase)) ? "Tailscale" : "A VPN";
    }

    static bool IsCgnat(string a) => V4(a) is { } v && v >> 22 == ((100u << 2) | 1);

    static uint? V4(string a)
    {
        var parts = a.Split('.');
        if (parts.Length != 4) return null;
        uint v = 0;
        foreach (var p in parts)
        {
            if (p.Length is 0 or > 3 || !p.All(char.IsAsciiDigit) || !uint.TryParse(p, out var n) || n > 255) return null;
            v = v << 8 | n;
        }
        return v;
    }

    static bool SameSubnet(string a, Interface i)
    {
        if (V4(a) is not { } x || V4(i.Addr) is not { } y || i.Prefix is < 1 or > 32) return false;
        var mask = i.Prefix == 32 ? uint.MaxValue : ~(uint.MaxValue >> i.Prefix);
        return (x & mask) == (y & mask);
    }

    /// <summary>"192.168.4.x": the network, as people recognise it.</summary>
    static string SubnetLabel(string a)
    {
        var parts = a.Split('.');
        return parts.Length == 4 ? string.Join(".", parts.Take(3)) + ".x" : a;
    }

    /// <summary>This computer's IPv4 interfaces (up, not loopback, not link-local), tunnels included. A tunnel adapter
    /// (Tailscale, WireGuard, a VPN client) is named by its adapter type or description.</summary>
    public static List<Interface> Interfaces()
    {
        var out_ = new List<Interface>();
        try
        {
            foreach (var n in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (n.OperationalStatus != OperationalStatus.Up || n.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                var desc = (n.Description + " " + n.Name).ToLowerInvariant();
                var tunnel = n.NetworkInterfaceType is NetworkInterfaceType.Tunnel or NetworkInterfaceType.Ppp
                             || desc.Contains("tailscale") || desc.Contains("wireguard") || desc.Contains("tap-") || desc.Contains("vpn") || desc.Contains("zerotier");
                var name = desc.Contains("tailscale") ? "tailscale" : tunnel ? "tun" : n.Name;
                foreach (var u in n.GetIPProperties().UnicastAddresses)
                {
                    if (u.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    var a = u.Address.ToString();
                    if (a.StartsWith("169.254.")) continue;
                    out_.Add(new Interface(name, a, u.PrefixLength is > 0 and <= 32 ? u.PrefixLength : 24));
                }
            }
        }
        catch (NetworkInformationException) { }
        return out_;
    }
}

/// <summary>
/// Keeps the facts the doctor needs from the hub's events (beta.14): since when each partner is down, how its last dial
/// ended, and when discovery last saw it. Feed it the events after PairingBook has resolved their ids. UI thread only.
/// </summary>
public sealed class ConnectionWatch
{
    /// <summary>Discovery counts as "seen" for this long.</summary>
    public static readonly TimeSpan SeenFor = TimeSpan.FromSeconds(60);
    readonly Dictionary<string, DateTime> _downSince = [];
    readonly Dictionary<string, ConnectionDoctor.Dial> _lastDial = [];
    readonly Dictionary<string, DateTime> _seenAt = [];

    /// <summary>At launch every partner is down until it connects.</summary>
    public void Start(IEnumerable<string> ids, DateTime now) { foreach (var id in ids) _downSince.TryAdd(id, now); }

    public void Handle(HubEvent e, DateTime now)
    {
        switch (e)
        {
            case HubEvent.Connected c: Forget(c.Partner); break;
            case HubEvent.Disconnected d:
                if (d.Reason == "forgotten") Forget(d.Partner); else _downSince.TryAdd(d.Partner, now);
                break;
            case HubEvent.Status s when s.Partner.Length > 0 && ConnectionDoctor.Classify(s.Text) is { } dial:
                _lastDial[s.Partner] = dial;
                break;
        }
    }

    /// <summary>Re-paired, renamed or connected: the id's history goes.</summary>
    public void Forget(string id) { _downSince.Remove(id); _lastDial.Remove(id); _seenAt.Remove(id); }

    public void Saw(IEnumerable<string> ids, DateTime now) { foreach (var id in ids) _seenAt[id] = now; }

    public List<ConnectionDoctor.Partner> Partners(IEnumerable<Partner> list, ISet<string> up, DateTime now) =>
        list.Where(p => !up.Contains(p.Id) && _downSince.ContainsKey(p.Id)).Select(p =>
        {
            var seen = _seenAt.TryGetValue(p.Id, out var at) && now - at <= SeenFor;
            return new ConnectionDoctor.Partner(p.Name, p.Hosts, p.Connects, seen,
                _lastDial.TryGetValue(p.Id, out var d) ? d : null, now - _downSince[p.Id]);
        }).ToList();
}
