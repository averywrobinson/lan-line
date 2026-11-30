namespace LanLine.Core;

/// <summary>
/// Lan-Line's small sounds, made in code so both apps sound the same and ship no audio files. 16-bit mono PCM WAV,
/// 44.1 kHz. Arrive (two soft notes rising, A5 → E6) and Sent (one short quiet tick) came in beta.10; the other
/// arrival sounds you can pick in Settings came in beta.12 (ArrivalSound). The same recipe as Chime in LanLineCore;
/// the tests pin the length, the bytes and the loudness.
/// </summary>
public static class Chime
{
    public enum Kind { Arrive, Sent, Bell, Drop, Ping, Pop, Glow }
    public const int SampleRate = 44_100;

    /// <summary>Times in whole milliseconds, so both platforms get exactly the same number of samples.</summary>
    sealed record Note(double Hz, int StartMs, int LengthMs, double Level);

    static Note[] Notes(Kind k) => k switch
    {
        Kind.Arrive => [new(880, 0, 160, 0.32), new(1318.51, 85, 340, 0.30)],
        Kind.Sent => [new(1567.98, 0, 70, 0.12)],
        // beta.12: one bell note (C6) with a quiet fifth ringing over it
        Kind.Bell => [new(1046.50, 0, 620, 0.30), new(1567.98, 0, 380, 0.10)],
        // two notes falling (E6 → B5)
        Kind.Drop => [new(1318.51, 0, 150, 0.30), new(987.77, 90, 330, 0.30)],
        // one bright, short note (B6)
        Kind.Ping => [new(1975.53, 0, 240, 0.30)],
        // two quick low notes (E5 → B5)
        Kind.Pop => [new(659.25, 0, 70, 0.34), new(987.77, 60, 110, 0.30)],
        // a soft C major arpeggio (C5, E5, G5)
        Kind.Glow => [new(523.25, 0, 300, 0.24), new(659.25, 90, 300, 0.24), new(783.99, 180, 400, 0.26)],
        _ => throw new ArgumentOutOfRangeException(nameof(k)),
    };

    /// <summary>Each note is a sine with a 4 ms fade-in and an exponential fade-out, plus a quiet octave above.</summary>
    public static short[] Samples(Kind k)
    {
        var ns = Notes(k);
        var endMs = ns.Max(n => n.StartMs + n.LengthMs);
        var count = endMs * SampleRate / 1000;
        var o = new short[count];
        for (var i = 0; i < count; i++)
        {
            var v = 0.0;
            foreach (var n in ns)
            {
                int first = n.StartMs * SampleRate / 1000, last = (n.StartMs + n.LengthMs) * SampleRate / 1000;
                if (i < first || i >= last) continue;
                double u = (double)(i - first) / SampleRate, len = n.LengthMs / 1000.0;
                var attack = Math.Min(1, u / 0.004);
                var decay = Math.Exp(-u * 5.0 / len);
                v += n.Level * attack * decay * (Math.Sin(2 * Math.PI * n.Hz * u) + 0.18 * Math.Sin(4 * Math.PI * n.Hz * u));
            }
            o[i] = (short)(Math.Clamp(v, -1, 1) * 32_000);
        }
        return o;
    }

    public static byte[] Wav(Kind k)
    {
        var s = Samples(k);
        using var ms = new MemoryStream();
        using var w = new BinaryWriter(ms);
        w.Write("RIFF"u8); w.Write(36 + s.Length * 2); w.Write("WAVE"u8);
        w.Write("fmt "u8); w.Write(16); w.Write((short)1); w.Write((short)1); w.Write(SampleRate); w.Write(SampleRate * 2); w.Write((short)2); w.Write((short)16);
        w.Write("data"u8); w.Write(s.Length * 2);
        foreach (var v in s) w.Write(v);
        w.Flush();
        return ms.ToArray();
    }
}

/// <summary>The sound for new items, picked in Settings (beta.12). Per computer; not synced between paired computers.
/// The same ids, names and sounds as ArrivalSound in LanLineCore.</summary>
public sealed record ArrivalSound(string Id, string Title, Chime.Kind? Kind)
{
    public static readonly ArrivalSound Chime = new("chime", "Chime", LanLine.Core.Chime.Kind.Arrive);
    public static readonly ArrivalSound None = new("none", "None", null);
    public static readonly IReadOnlyList<ArrivalSound> All =
    [
        Chime,
        new("bell", "Bell", LanLine.Core.Chime.Kind.Bell),
        new("drop", "Drop", LanLine.Core.Chime.Kind.Drop),
        new("ping", "Ping", LanLine.Core.Chime.Kind.Ping),
        new("pop", "Pop", LanLine.Core.Chime.Kind.Pop),
        new("glow", "Glow", LanLine.Core.Chime.Kind.Glow),
        None,
    ];

    /// <summary>The sound before the setting existed.</summary>
    public static ArrivalSound Standard => Chime;

    /// <summary>A saved id back to a sound; anything unknown (a newer app's choice, a hand edit) is the standard one.</summary>
    public static ArrivalSound From(string? id) => All.FirstOrDefault(s => s.Id == id) ?? Standard;
}

/// <summary>When the app plays a sound (beta.10). Pure: the app asks, then plays.</summary>
public sealed class SoundGate
{
    public DateTime? LastArrive { get; private set; }
    /// <summary>Bursts get one chime.</summary>
    public static readonly TimeSpan Gap = TimeSpan.FromSeconds(1.5);

    /// <summary>A notification plays its own sound, so only chime when none is shown.</summary>
    public bool Arrive(bool soundsOn, bool notificationShown, DateTime now)
    {
        if (!soundsOn || notificationShown) return false;
        if (LastArrive is { } l && now - l < Gap) return false;
        LastArrive = now;
        return true;
    }
}
