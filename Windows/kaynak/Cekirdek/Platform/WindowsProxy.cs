using System.ComponentModel;
using System.Net;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using Microsoft.Win32;

namespace Gecit.Platform;

/// <summary>
/// Windows kullanıcı proxy ayarı (Ayarlar › Ağ › Proxy). WinINet'in resmî arayüzüyle okunur ve yazılır;
/// kayıt defterine elle dokunulmaz. Yönetici izni gerekmez.
/// </summary>
[SupportedOSPlatform("windows")]
public sealed class WindowsProxy : ISystemProxy
{
    private const int OptionPerConnection = 75, OptionSettingsChanged = 39, OptionRefresh = 37;
    private const int PerConnFlags = 1, PerConnAutoConfigUrl = 4, PerConnFlagsUi = 10;
    private const int FlagDirect = 1, FlagAutoProxyUrl = 4, FlagAutoDetect = 8;

    public IReadOnlyList<string> Connections()
    {
        var result = new List<string> { "" };
        using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Internet Settings\Connections");
        if (key is not null)
            result.AddRange(key.GetValueNames().Where(n => n.Length > 0
                && n is not ("DefaultConnectionSettings" or "SavedLegacySettings" or "WinHttpSettings")));
        return result;
    }

    public ProxyState Read(string connection)
    {
        var (flags, url) = Query(connection);
        return new ProxyState((flags & FlagAutoProxyUrl) != 0, (flags & FlagAutoDetect) != 0, url);
    }

    public void Write(string connection, ProxyState state)
    {
        // Elle girilen proxy (PROXY_TYPE_PROXY) ve diğer bayraklar olduğu gibi kalır.
        var flags = Query(connection).Flags & ~(FlagAutoProxyUrl | FlagAutoDetect) | FlagDirect;
        if (state.PacEnabled) flags |= FlagAutoProxyUrl;
        if (state.AutoDetect) flags |= FlagAutoDetect;
        var url = Marshal.StringToHGlobalUni(state.PacUrl ?? "");
        try
        {
            WithList(connection,
                [new Option { Id = PerConnFlags, Value = flags }, new Option { Id = PerConnAutoConfigUrl, Value = url }],
                (list, size) => InternetSetOption(IntPtr.Zero, OptionPerConnection, list, size), "yazılamadı");
        }
        finally { Marshal.FreeHGlobal(url); }
    }

    public void NotifyChanged()
    {
        InternetSetOption(IntPtr.Zero, OptionSettingsChanged, IntPtr.Zero, 0);
        InternetSetOption(IntPtr.Zero, OptionRefresh, IntPtr.Zero, 0);
    }

    public IWebProxy VerificationProxy() => new WinHttpPacProxy(this);

    private static (int Flags, string? Url) Query(string connection)
    {
        // FLAGS_UI, "Ayarları otomatik algıla" kutusunun gerçek durumunu verir; eski sürümlerde FLAGS'e dönülür.
        try { return Query(connection, PerConnFlagsUi); }
        catch (Win32Exception) { return Query(connection, PerConnFlags); }
    }

    private static (int Flags, string? Url) Query(string connection, int flagsOption)
    {
        var options = new[] { new Option { Id = flagsOption }, new Option { Id = PerConnAutoConfigUrl } };
        WithList(connection, options, (list, size) => InternetQueryOption(IntPtr.Zero, OptionPerConnection, list, ref size), "okunamadı");
        var pointer = (IntPtr)options[1].Value;
        var url = pointer == IntPtr.Zero ? null : Marshal.PtrToStringUni(pointer);
        if (pointer != IntPtr.Zero) GlobalFree(pointer);
        return ((int)(options[0].Value & 0xFFFF_FFFF), string.IsNullOrEmpty(url) ? null : url);
    }

    /// <summary>INTERNET_PER_CONN_OPTION_LIST yapısını hazırlar, çağrıyı yapar ve sonuçları geri kopyalar.</summary>
    private static void WithList(string connection, Option[] options, Func<IntPtr, int, bool> call, string problem)
    {
        var optionSize = Marshal.SizeOf<Option>();
        var array = Marshal.AllocHGlobal(optionSize * options.Length);
        var name = connection.Length == 0 ? IntPtr.Zero : Marshal.StringToHGlobalUni(connection);
        var size = Marshal.SizeOf<OptionList>();
        var pointer = Marshal.AllocHGlobal(size);
        try
        {
            for (var i = 0; i < options.Length; i++) Marshal.StructureToPtr(options[i], array + i * optionSize, false);
            Marshal.StructureToPtr(new OptionList { Size = size, Connection = name, Count = options.Length, Options = array }, pointer, false);
            if (!call(pointer, size))
                throw new Win32Exception(Marshal.GetLastPInvokeError(), $"Windows proxy ayarı {problem} (kod {Marshal.GetLastPInvokeError()}).");
            for (var i = 0; i < options.Length; i++) options[i] = Marshal.PtrToStructure<Option>(array + i * optionSize);
        }
        finally
        {
            Marshal.FreeHGlobal(pointer);
            Marshal.FreeHGlobal(array);
            if (name != IntPtr.Zero) Marshal.FreeHGlobal(name);
        }
    }

    // Uygulama yalnızca 64 bit yayınlanır: birleşim (union) 8 bayttır ve 8'e hizalanır.
    [StructLayout(LayoutKind.Sequential)]
    private struct Option
    {
        public int Id;
        public long Value;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct OptionList
    {
        public int Size;
        public IntPtr Connection;
        public int Count;
        public int Error;
        public IntPtr Options;
    }

    [DllImport("wininet.dll", EntryPoint = "InternetSetOptionW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool InternetSetOption(IntPtr internet, int option, IntPtr buffer, int length);

    [DllImport("wininet.dll", EntryPoint = "InternetQueryOptionW", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool InternetQueryOption(IntPtr internet, int option, IntPtr buffer, ref int length);

    [DllImport("kernel32.dll")]
    internal static extern IntPtr GlobalFree(IntPtr memory);
}

/// <summary>
/// PAC betiğini Windows'un kendi motoruna (WinHTTP) çalıştırtır. Böylece doğrulama, Geçit'in kendi
/// varsayımını değil, Windows'un verdiği yolu ölçer.
/// </summary>
[SupportedOSPlatform("windows")]
public sealed class WinHttpPacProxy(ISystemProxy system) : IWebProxy
{
    private const int AccessNoProxy = 1, AccessNamedProxy = 3, AutoProxyConfigUrl = 2;
    /// <summary>Hizmet seçimi değişince eski PAC yanıtı kullanılmasın.</summary>
    private const int NoCacheClient = 0x0008_0000, NoCacheService = 0x0010_0000;

    public ICredentials? Credentials { get; set; }
    public bool IsBypassed(Uri host) => GetProxy(host) is null;

    public Uri? GetProxy(Uri destination)
    {
        var state = system.Read("");
        if (!state.PacEnabled || state.PacUrl is null) return null;
        var scheme = destination.Scheme is "wss" or "https" ? "https" : "http";
        return Evaluate(state.PacUrl, $"{scheme}://{destination.IdnHost}/", out _);
    }

    /// <summary>PAC sonucu; doğrudan bağlantı ya da hata varsa null. Hata kodu <paramref name="error"/> ile döner.</summary>
    public static Uri? Evaluate(string pacUrl, string url, out int error)
    {
        error = 0;
        var session = WinHttpOpen("Gecit", AccessNoProxy, IntPtr.Zero, IntPtr.Zero, 0);
        if (session == IntPtr.Zero) { error = Marshal.GetLastPInvokeError(); return null; }
        var config = Marshal.StringToHGlobalUni(pacUrl);
        try
        {
            var options = new AutoProxyOptions { Flags = AutoProxyConfigUrl | NoCacheClient | NoCacheService, AutoConfigUrl = config };
            if (!WinHttpGetProxyForUrl(session, url, ref options, out var info))
            {
                error = Marshal.GetLastPInvokeError();
                return null;
            }
            var list = info.Proxy == IntPtr.Zero ? null : Marshal.PtrToStringUni(info.Proxy);
            if (info.Proxy != IntPtr.Zero) WindowsProxy.GlobalFree(info.Proxy);
            if (info.Bypass != IntPtr.Zero) WindowsProxy.GlobalFree(info.Bypass);
            if (info.AccessType != AccessNamedProxy || list is null) return null;
            var first = list.Split([';', ' '], StringSplitOptions.RemoveEmptyEntries).FirstOrDefault(p => p.Contains(':'));
            return first is null ? null : new Uri("http://" + first);
        }
        finally
        {
            Marshal.FreeHGlobal(config);
            WinHttpCloseHandle(session);
        }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct AutoProxyOptions
    {
        public int Flags;
        public int AutoDetectFlags;
        public IntPtr AutoConfigUrl;
        public IntPtr Reserved;
        public int ReservedValue;
        public int AutoLogon;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProxyInfo
    {
        public int AccessType;
        public IntPtr Proxy;
        public IntPtr Bypass;
    }

    [DllImport("winhttp.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr WinHttpOpen(string agent, int accessType, IntPtr proxy, IntPtr bypass, int flags);

    [DllImport("winhttp.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool WinHttpGetProxyForUrl(IntPtr session, string url, ref AutoProxyOptions options, out ProxyInfo info);

    [DllImport("winhttp.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool WinHttpCloseHandle(IntPtr handle);
}
