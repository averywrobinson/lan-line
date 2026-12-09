using System.Net;
using System.Runtime.InteropServices;
using LanLine.Core;

namespace LanLine.App;

/// <summary>
/// Bonjour on Windows (beta.12): advertises this PC as "_lanline._tcp" with Windows' own DNS-SD
/// (DnsServiceRegister, Windows 10 1809 and later), so an iPhone finds it again on a new network. No Bonjour
/// install is needed. Where the API is missing or refuses, Lan-Line works as before (the UDP answer).
/// </summary>
static class DnsSd
{
    [StructLayout(LayoutKind.Sequential)]
    struct RegisterRequest
    {
        public uint Version;          // DNS_QUERY_REQUEST_VERSION1
        public uint InterfaceIndex;   // 0 = every interface
        public IntPtr ServiceInstance;
        public IntPtr Completion;
        public IntPtr Context;
        public IntPtr Credentials;
        public int UnicastEnabled;
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    delegate void Complete(uint status, IntPtr context, IntPtr instance);

    [DllImport("dnsapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    static extern IntPtr DnsServiceConstructInstance(string serviceName, string hostName, IntPtr ip4, IntPtr ip6, ushort port, ushort priority, ushort weight,
        uint propertiesCount, [MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] keys,
        [MarshalAs(UnmanagedType.LPArray, ArraySubType = UnmanagedType.LPWStr)] string[] values);
    [DllImport("dnsapi.dll", ExactSpelling = true)] static extern void DnsServiceFreeInstance(IntPtr instance);
    [DllImport("dnsapi.dll", ExactSpelling = true)] static extern uint DnsServiceRegister(IntPtr request, IntPtr cancel);
    [DllImport("dnsapi.dll", ExactSpelling = true)] static extern uint DnsServiceDeRegister(IntPtr request, IntPtr cancel);

    const uint DNS_REQUEST_PENDING = 9506;

    /// <summary>Register; dispose to withdraw it. null when Windows refused (or has no DNS-SD).</summary>
    public static IDisposable? Register(string instanceName, string host, int port, Dictionary<string, string> txt, string? ipv4)
    {
        try { return Advert.Start(instanceName, host, port, txt, ipv4); }
        catch (Exception) { return null; }   // EntryPointNotFound on old Windows, a DllNotFound, a refusal
    }

    sealed class Advert : IDisposable
    {
        IntPtr _request, _instance, _ip4;
        readonly Complete _done;   // kept alive while Windows may call it
        GCHandle _self;
        bool _withdrawn;
        int _pendingCallbacks;

        Advert() => _done = OnComplete;

        public static Advert? Start(string instanceName, string host, int port, Dictionary<string, string> txt, string? ipv4)
        {
            var a = new Advert();
            var name = new string(instanceName.Where(c => !char.IsControl(c) && c != '.').Take(63).ToArray());
            if (name.Length == 0) name = "Lan-Line";
            if (ipv4 != null && IPAddress.TryParse(ipv4, out var ip) && ip.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork)
            {
                a._ip4 = Marshal.AllocHGlobal(4);
                Marshal.Copy(ip.GetAddressBytes(), 0, a._ip4, 4);   // IP4_ADDRESS: network byte order, as in in_addr
            }
            var keys = txt.Keys.OrderBy(k => k, StringComparer.Ordinal).ToArray();
            var values = keys.Select(k => txt[k]).ToArray();
            a._instance = DnsServiceConstructInstance($"{name}.{Bonjour.ServiceType}.local", host, a._ip4, IntPtr.Zero, (ushort)port, 0, 0, (uint)keys.Length, keys, values);
            if (a._instance == IntPtr.Zero) { a.Free(); return null; }
            var req = new RegisterRequest { Version = 1, ServiceInstance = a._instance, Completion = Marshal.GetFunctionPointerForDelegate(a._done) };
            a._request = Marshal.AllocHGlobal(Marshal.SizeOf<RegisterRequest>());
            Marshal.StructureToPtr(req, a._request, false);
            a._pendingCallbacks = 1;
            a._self = GCHandle.Alloc(a);   // Windows calls back later; the advert must outlive this method
            var rc = DnsServiceRegister(a._request, IntPtr.Zero);
            if (rc == 0)
            {
                lock (a) { a._pendingCallbacks--; }
                return a;
            }
            if (rc != DNS_REQUEST_PENDING)
            {
                a._pendingCallbacks = 0;
                a.Free();
                return null;
            }
            return a;
        }

        void OnComplete(uint status, IntPtr context, IntPtr instance)
        {
            if (instance != IntPtr.Zero && instance != _instance) DnsServiceFreeInstance(instance);   // Windows' copy of the result
            lock (this)
            {
                if (_pendingCallbacks > 0) _pendingCallbacks--;
                if (_withdrawn && _pendingCallbacks == 0) Free();   // both register and deregister callbacks finished
            }
        }

        public void Dispose()
        {
            lock (this)
            {
                if (_withdrawn || _request == IntPtr.Zero) return;
                _withdrawn = true;
                _pendingCallbacks++;
                var rc = DnsServiceDeRegister(_request, IntPtr.Zero);
                if (rc != DNS_REQUEST_PENDING)
                {
                    _pendingCallbacks--;
                    if (_pendingCallbacks == 0) Free();
                }
            }
        }

        void Free()
        {
            if (_instance != IntPtr.Zero) { DnsServiceFreeInstance(_instance); _instance = IntPtr.Zero; }
            if (_request != IntPtr.Zero) { Marshal.FreeHGlobal(_request); _request = IntPtr.Zero; }
            if (_ip4 != IntPtr.Zero) { Marshal.FreeHGlobal(_ip4); _ip4 = IntPtr.Zero; }
            if (_self.IsAllocated) _self.Free();
        }
    }
}
