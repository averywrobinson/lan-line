using System.Buffers;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading.Channels;

namespace LanLine.Core;

enum LinkEventKind { Ready, Text, Data, Closed }

readonly record struct LinkEvent(LinkEventKind Kind, string? Text = null, byte[]? Data = null, int Offset = 0, int Length = 0, string? Reason = null);

/// <summary>
/// One WebSocket (dialed with ClientWebSocket, or accepted by <see cref="Listener"/>).
/// Its callbacks are posted to the Session queue; IsClosed and the handler are only touched there.
/// Sends go through one channel, so at most one SendAsync is ever in flight.
/// </summary>
sealed class Link
{
    /// <summary>Room for a clipboard picture (beta.10); older versions take 2 MiB and are never sent one (pictures only
    /// go to a partner with the "clip" cap).</summary>
    const int MaxMessage = 16 << 20;
    /// <summary>The first message on a connection is the hello (or its answer): small. Until one whole message
    /// has arrived, nothing bigger is buffered, so a stranger can't make the listener hold megabytes.</summary>
    internal const int FirstMessage = 64 << 10;
    readonly SerialQueue _q;
    Action<Link, LinkEvent> _onEvent;
    readonly CancellationTokenSource _cts = new();
    readonly Channel<(byte[] Data, int Length, bool Pooled, WebSocketMessageType Type, Action<bool>? Done)> _sendQ =
        Channel.CreateUnbounded<(byte[], int, bool, WebSocketMessageType, Action<bool>?)>(new UnboundedChannelOptions { SingleReader = true });
    WebSocket? _ws;

    public DateTime OpenedAt { get; }
    public string Peer { get; }
    public bool IsClosed { get; private set; }
    /// <summary>Set once the v2 handshake is done: from then on every message is sealed and plaintext is refused.</summary>
    public SecureChannel? Secure { get; set; }

    Link(SerialQueue q, Action<Link, LinkEvent> onEvent, DateTime openedAt, string peer)
    {
        _q = q; _onEvent = onEvent; OpenedAt = openedAt; Peer = peer;
    }

    public static Link Dial(string host, int port, TimeSpan timeout, SerialQueue q, DateTime openedAt, Action<Link, LinkEvent> onEvent)
    {
        var l = new Link(q, onEvent, openedAt, host);
        _ = l.DialAsync(host, port, timeout);
        return l;
    }

    /// <summary>Wrap an accepted server-side socket. Call on the queue; starts reading at once.</summary>
    public static Link Accepted(WebSocket ws, string peer, SerialQueue q, DateTime openedAt, Action<Link, LinkEvent> onEvent)
    {
        var l = new Link(q, onEvent, openedAt, peer) { _ws = ws };
        l.StartLoops(ws);
        return l;
    }

    async Task DialAsync(string host, int port, TimeSpan timeout)
    {
        var ws = new ClientWebSocket();
        ws.Options.KeepAliveInterval = TimeSpan.FromSeconds(15);
        using var to = CancellationTokenSource.CreateLinkedTokenSource(_cts.Token);
        to.CancelAfter(timeout);
        try
        {
            // Every Lan-Line listener is IPv4, and a .local name often resolves to IPv6 first: dial its IPv4 address (beta.13).
            var target = host;
            if (!IPAddress.TryParse(host, out _))
            {
                var v4 = (await Dns.GetHostAddressesAsync(host, AddressFamily.InterNetwork, to.Token).ConfigureAwait(false)).FirstOrDefault();
                if (v4 != null) target = v4.ToString();
            }
            await ws.ConnectAsync(new Uri($"ws://{target}:{port}/lan-line"), to.Token).ConfigureAwait(false);
        }
        catch (Exception e)
        {
            ws.Dispose();
            var why = to.IsCancellationRequested && !_cts.IsCancellationRequested ? "dial timeout" : Short(e);
            _q.Post(() => Finish($"unreachable {host}: {why}"));
            return;
        }
        _q.Post(() =>
        {
            if (IsClosed) { ws.Abort(); ws.Dispose(); return; }
            _ws = ws;
            StartLoops(ws);
            _onEvent(this, new LinkEvent(LinkEventKind.Ready));
        });
    }

    void StartLoops(WebSocket ws)
    {
        _ = Task.Run(() => ReceiveLoop(ws));
        _ = Task.Run(() => SendLoop(ws));
    }

    async Task ReceiveLoop(WebSocket ws)
    {
        var buf = new byte[64 * 1024];
        using var ms = new MemoryStream();
        var first = true;
        try
        {
            while (true)
            {
                var r = await ws.ReceiveAsync(buf, _cts.Token).ConfigureAwait(false);
                if (r.MessageType == WebSocketMessageType.Close) { _q.Post(() => Finish("closed by peer")); return; }
                ms.Write(buf, 0, r.Count);
                if (ms.Length > (first ? FirstMessage : MaxMessage)) { _q.Post(() => Finish("message too big")); return; }
                if (!r.EndOfMessage) continue;
                first = false;
                var len = (int)ms.Length;
                if (r.MessageType == WebSocketMessageType.Text)
                {
                    var ev = new LinkEvent(LinkEventKind.Text, Text: Encoding.UTF8.GetString(ms.GetBuffer(), 0, len));
                    _q.Post(() => { if (!IsClosed) Deliver(ev); });
                }
                else
                {
                    var rented = ArrayPool<byte>.Shared.Rent(len);
                    ms.GetBuffer().AsSpan(0, len).CopyTo(rented);
                    _q.Post(() => { try { if (!IsClosed) Deliver(new LinkEvent(LinkEventKind.Data, Data: rented, Offset: 0, Length: len)); } finally { ArrayPool<byte>.Shared.Return(rented); } });
                }
                ms.SetLength(0);
                if (ms.Capacity > 1 << 20) ms.Capacity = 0;
            }
        }
        catch (Exception e)
        {
            _q.Post(() => Finish($"receive: {Short(e)}"));
        }
    }

    async Task SendLoop(WebSocket ws)
    {
        try
        {
            await foreach (var m in _sendQ.Reader.ReadAllAsync(_cts.Token).ConfigureAwait(false))
            {
                var ok = true;
                try { await ws.SendAsync(new ArraySegment<byte>(m.Data, 0, m.Length), m.Type, true, _cts.Token).ConfigureAwait(false); }
                catch (Exception) { ok = false; }
                finally { if (m.Pooled) ArrayPool<byte>.Shared.Return(m.Data); }
                if (m.Done is { } done) _q.Post(() => done(ok));
                if (!ok) { _q.Post(() => Finish("send failed")); return; }
            }
        }
        catch (OperationCanceledException) { }
    }

    /// <summary>On the queue, in arrival order, so the receive counter matches the sender's.</summary>
    void Deliver(LinkEvent ev)
    {
        if (Secure is { } ch)
        {
            if (ev.Kind == LinkEventKind.Text) { Finish("plaintext after the handshake"); return; }
            if (ch.OpenPooled(ev.Data!.AsSpan(ev.Offset, ev.Length)) is not { } m) { Finish("decrypt failed"); return; }
            try
            {
                if (m.Kind == ChannelKind.Chunk)
                    _onEvent(this, new LinkEvent(LinkEventKind.Data, Data: m.Buffer, Offset: m.Offset, Length: m.Length));
                else
                    _onEvent(this, new LinkEvent(LinkEventKind.Text, Text: Encoding.UTF8.GetString(m.Buffer, m.Offset, m.Length)));
            }
            finally { ArrayPool<byte>.Shared.Return(m.Buffer); }
            return;
        }
        _onEvent(this, ev);
    }

    /// <summary>Hand the link's events to someone else (the Hub routes an accepted link to its partner's Session). On the queue.</summary>
    public void Retarget(Action<Link, LinkEvent> onEvent) { if (!IsClosed) _onEvent = onEvent; }

    public void SendText(string s, Action<bool>? done = null)
    {
        if (Secure != null) SendSealed(ChannelKind.Control, Encoding.UTF8.GetBytes(s), done);
        else { var b = Encoding.UTF8.GetBytes(s); Enqueue(b, b.Length, false, WebSocketMessageType.Text, done); }
    }

    public void SendData(ReadOnlySpan<byte> d, Action<bool>? done = null)
    {
        if (Secure != null) { SendSealed(ChannelKind.Chunk, d, done); return; }
        var buf = ArrayPool<byte>.Shared.Rent(d.Length);
        d.CopyTo(buf);
        Enqueue(buf, d.Length, pooled: true, WebSocketMessageType.Binary, done);
    }

    /// <summary>Seal at enqueue time (on the queue): the send channel is FIFO, so counters reach the wire in order.</summary>
    void SendSealed(ChannelKind kind, ReadOnlySpan<byte> payload, Action<bool>? done)
    {
        if (IsClosed || Secure is not { } ch) { if (done != null) _q.Post(() => done(false)); return; }
        if (ch.SealPooled(kind, payload) is not { } s)
        {
            if (done != null) _q.Post(() => done(false));
            Finish("message limit reached; reconnecting for fresh keys");
            return;
        }
        Enqueue(s.Buffer, s.Length, pooled: true, WebSocketMessageType.Binary, done);
    }

    void Enqueue(byte[] d, int len, bool pooled, WebSocketMessageType t, Action<bool>? done)
    {
        if (IsClosed || !_sendQ.Writer.TryWrite((d, len, pooled, t, done)))
        {
            if (pooled) ArrayPool<byte>.Shared.Return(d);
            if (done != null) _q.Post(() => done(false));
        }
    }

    /// <summary>Tear the connection down; reports Closed(reason) once. Call on the queue.</summary>
    public void Close(string reason) => Finish(reason);

    void Finish(string reason)
    {
        if (IsClosed) return;
        IsClosed = true;
        _cts.Cancel();
        _sendQ.Writer.TryComplete();
        while (_sendQ.Reader.TryRead(out var rem))
        {
            if (rem.Pooled) ArrayPool<byte>.Shared.Return(rem.Data);
        }
        try { _ws?.Abort(); _ws?.Dispose(); } catch (Exception) { }
        Secure?.Dispose();
        _onEvent(this, new LinkEvent(LinkEventKind.Closed, Reason: reason));
    }

    static string Short(Exception e) => (e.InnerException ?? e).Message;
}

/// <summary>
/// The listener role: a TCP listener that answers the HTTP upgrade and hands the stream to the standard
/// library's WebSocket (framing is never hand-written). The Mac uses Network.framework instead; this exists
/// so the PC can run tests and the "Mac selftest dials the PC" direction.
/// </summary>
sealed class Listener
{
    readonly TcpListener _tcp;
    readonly Action<WebSocket, string> _accepted;   // called on a pool thread
    public int Port { get; }

    public Listener(string? bindHost, int port, Action<WebSocket, string> accepted)
    {
        _tcp = new TcpListener(bindHost == null ? IPAddress.Any : IPAddress.Parse(bindHost), port);
        _tcp.Server.SetSocketOption(SocketOptionLevel.Socket, SocketOptionName.ReuseAddress, true);
        _tcp.Start();
        Port = ((IPEndPoint)_tcp.LocalEndpoint).Port;
        _accepted = accepted;
        _ = Task.Run(AcceptLoop);
    }

    public void Stop() { try { _tcp.Stop(); } catch (Exception) { } }

    async Task AcceptLoop()
    {
        while (true)
        {
            TcpClient c;
            try { c = await _tcp.AcceptTcpClientAsync().ConfigureAwait(false); } catch (Exception) { return; }
            _ = Task.Run(() => Upgrade(c));
        }
    }

    async Task Upgrade(TcpClient c)
    {
        try
        {
            c.NoDelay = true;
            var s = c.GetStream();
            using var to = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var buf = new byte[8192];
            var total = 0;
            var end = -1;
            while (total < buf.Length)
            {
                var n = await s.ReadAsync(buf.AsMemory(total, buf.Length - total), to.Token).ConfigureAwait(false);
                if (n == 0) { c.Dispose(); return; }
                total += n;
                end = buf.AsSpan(0, total).IndexOf("\r\n\r\n"u8);
                if (end >= 0) break;
            }
            if (end < 0) { c.Dispose(); return; }
            var lines = Encoding.ASCII.GetString(buf, 0, end).Split("\r\n");
            if (lines.Length == 0 || !lines[0].StartsWith("GET ", StringComparison.Ordinal)) { c.Dispose(); return; }
            string? key = null, upgrade = null, connection = null, version = null;
            for (var i = 1; i < lines.Length; i++)
            {
                var colon = lines[i].IndexOf(':');
                if (colon <= 0) continue;
                var h = lines[i][..colon].Trim();
                var v = lines[i][(colon + 1)..].Trim();
                if (h.Equals("Sec-WebSocket-Key", StringComparison.OrdinalIgnoreCase)) key = v;
                else if (h.Equals("Upgrade", StringComparison.OrdinalIgnoreCase)) upgrade = v;
                else if (h.Equals("Connection", StringComparison.OrdinalIgnoreCase)) connection = v;
                else if (h.Equals("Sec-WebSocket-Version", StringComparison.OrdinalIgnoreCase)) version = v;
            }
            if (string.IsNullOrEmpty(key)
                || upgrade?.Contains("websocket", StringComparison.OrdinalIgnoreCase) != true
                || connection?.Contains("upgrade", StringComparison.OrdinalIgnoreCase) != true
                || version != "13")
            {
                c.Dispose(); return;
            }
            var accept = Convert.ToBase64String(SHA1.HashData(Encoding.ASCII.GetBytes(key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
            var resp = Encoding.ASCII.GetBytes($"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\n\r\n");
            await s.WriteAsync(resp, to.Token).ConfigureAwait(false);
            var ws = WebSocket.CreateFromStream(s, new WebSocketCreationOptions { IsServer = true, KeepAliveInterval = TimeSpan.FromSeconds(15) });
            _accepted(ws, c.Client.RemoteEndPoint?.ToString() ?? "?");
        }
        catch (Exception) { c.Dispose(); }
    }
}
