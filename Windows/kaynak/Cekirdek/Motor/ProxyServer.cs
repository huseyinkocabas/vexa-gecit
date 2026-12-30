using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;

namespace Gecit.Engine;

public sealed record EngineConfig
{
    public int Port { get; init; } = GecitInfo.DefaultPort;
    public Strategy Strategy { get; init; } = Strategy.TlsRecordSni;
    public DohProvider Provider { get; init; } = DohProvider.Cloudflare;
    public bool IncludeIPv6 { get; init; }
    /// <summary>Yalnızca testler için: kapsam, port ve yerel ağ sınırlarını kaldırır.</summary>
    public bool AllowAnyHost { get; init; }
    public string Token { get; init; } = Guid.NewGuid().ToString("N");
    public ServiceScope Scope { get; init; } = new();
    public bool NativeBridge { get; init; }
}

/// <summary>
/// Yalnızca loopback'te dinleyen HTTP proxy ve PAC sunucusu. Desteklenen hizmetlerin ilk TLS
/// kaydına seçili yöntemi uygular; TLS içeriği çözülmez.
/// </summary>
public sealed class ProxyServer : IDisposable
{
    private const int MaxSessions = 1024;
    private readonly TcpListener _listener;
    private readonly byte[] _token;
    private int _sessions;
    private int _nativeClient;
    private volatile int _strategy, _robloxStrategy;
    private volatile bool _nativeEnabled = true;

    public ProxyServer(EngineConfig config, EngineLog log)
    {
        Config = config;
        Log = log;
        _strategy = _robloxStrategy = (int)config.Strategy;
        _token = Encoding.UTF8.GetBytes(config.Token);
        Dns = new DohResolver(config.Provider, config.IncludeIPv6, Stats);
        PacData = Encoding.UTF8.GetBytes(Pac.Script(config.Port, config.Scope.Suffixes, config.Scope.ExactHosts));
        _listener = new TcpListener(IPAddress.Loopback, config.Port);
        // Windows'ta başka bir süreç aynı porta ortak olup trafiği çekemesin.
        if (OperatingSystem.IsWindows()) _listener.ExclusiveAddressUse = true;
    }

    public EngineConfig Config { get; }
    public EngineLog Log { get; }
    public EngineStats Stats { get; } = new();
    public DohResolver Dns { get; }
    public byte[] PacData { get; }

    /// <summary>Süreçten çıkış isteği; testlerde değiştirilebilir.</summary>
    public Action<int> Exit { get; init; } = Environment.Exit;

    /// <summary>Yalnızca testler için: adı DoH yerine bununla çözer.</summary>
    public Func<string, string[]>? TestResolver { get; init; }

    public Strategy StrategyFor(string host) => (Strategy)(RobloxDomains.Matches(host) ? _robloxStrategy : _strategy);
    public Route RouteFor(string host) => Config.Scope.RouteFor(host, Config.NativeBridge, _nativeEnabled);

    /// <summary>Dinlemeye başlar; port doluysa SocketException fırlatır.</summary>
    public void Start() => _listener.Start(512);

    public async Task AcceptLoopAsync(CancellationToken ct = default)
    {
        while (!ct.IsCancellationRequested)
        {
            Socket client;
            try { client = await _listener.AcceptSocketAsync(ct).ConfigureAwait(false); }
            catch (SocketException) { await Task.Delay(50, ct).ConfigureAwait(false); continue; }
            catch (Exception e) when (e is OperationCanceledException or ObjectDisposedException) { return; }

            if (Interlocked.Increment(ref _sessions) > MaxSessions)
            {
                Interlocked.Decrement(ref _sessions);
                Stats.Failure("eşzamanlı bağlantı sınırı aşıldı");
                client.Dispose();
                continue;
            }
            _ = Task.Run(async () =>
            {
                try { await new ClientSession(client, this).RunAsync().ConfigureAwait(false); }
                finally { Interlocked.Decrement(ref _sessions); }
            }, CancellationToken.None);
        }
    }

    // ---- Roblox köprüsünün yaşam döngüsü ----

    /// <summary>
    /// Roblox, Geçit'ten uzun yaşayabilir. Sahip süreç ölünce köprü olağan doğrudan aktarıma döner ve
    /// Roblox süreci kapanınca kendisi de kapanır.
    /// </summary>
    public async Task WatchNativeOwnerAsync(int ownerPid)
    {
        await ProcessWatch.WaitForExitAsync(ownerPid).ConfigureAwait(false);
        _nativeEnabled = false;
        if (Volatile.Read(ref _nativeClient) != 0) return;
        await Task.Delay(TimeSpan.FromSeconds(30)).ConfigureAwait(false);
        if (Volatile.Read(ref _nativeClient) == 0) Exit(0);
    }

    private async Task WatchNativeClientAsync(int pid)
    {
        var name = ProcessWatch.NameOf(pid);
        Volatile.Write(ref _nativeClient, pid);
        await ProcessWatch.WaitForExitAsync(pid).ConfigureAwait(false);
        // Roblox güncellenirken kendini yeniden başlatabilir; ardılı ~6 sn beklenir.
        for (var i = 0; i < 20 && Volatile.Read(ref _nativeClient) == pid; i++)
        {
            if (name is null || !name.StartsWith(ProcessWatch.RobloxProcessName, StringComparison.OrdinalIgnoreCase)) break;
            if (ProcessWatch.FindByName(ProcessWatch.RobloxProcessName).FirstOrDefault(p => p != pid) is var next and not 0)
            {
                await WatchNativeClientAsync(next).ConfigureAwait(false);
                return;
            }
            await Task.Delay(300).ConfigureAwait(false);
        }
        if (Volatile.Read(ref _nativeClient) == pid) Exit(0);
    }

    // ---- Kontrol uç noktaları ----

    public (int Code, string Type, byte[] Body) Control(string path, IReadOnlyDictionary<string, string> query, string? token)
    {
        if (token is null || !CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(token), _token))
            return Text(403, "forbidden\n");
        switch (path)
        {
            case "/health":
                return (200, "application/json", Stats.Snapshot((Strategy)_strategy, Config.Provider,
                    Config.Scope.RobloxEnabled ? (Strategy)_robloxStrategy : null,
                    Config.NativeBridge ? _nativeEnabled : null).ToJson());
            case "/native/active" when Config.NativeBridge && query.GetValueOrDefault("enabled") is "0" or "1":
                _nativeEnabled = query["enabled"] == "1";
                return Text(200, "ok\n");
            case "/native/client" when Config.NativeBridge && int.TryParse(query.GetValueOrDefault("pid"), out var pid)
                                       && pid > 1 && ProcessWatch.IsRunning(pid):
                if (Volatile.Read(ref _nativeClient) != pid) _ = Task.Run(() => WatchNativeClientAsync(pid));
                return Text(200, "ok\n");
            case "/strategy" when StrategyInfo.Parse(query.GetValueOrDefault("name")) is { } s:
                _strategy = (int)s;
                Log.Info($"yöntem: {s.Id()}");
                return Text(200, "ok\n");
            case "/roblox-strategy" when Config.Scope.RobloxEnabled && StrategyInfo.Parse(query.GetValueOrDefault("name")) is { } s:
                _robloxStrategy = (int)s;
                return Text(200, "ok\n");
            case "/flush":
                Dns.Flush();
                return Text(200, "ok\n");
            case "/quit":
                _ = Task.Delay(100).ContinueWith(_ => Exit(0), TaskScheduler.Default);
                return Text(200, "bye\n");
            case "/native/active" or "/native/client" or "/strategy" or "/roblox-strategy":
                return Text(400, "geçersiz istek\n");
            default:
                return Text(404, "not found\n");
        }

        static (int, string, byte[]) Text(int code, string body) => (code, "text/plain; charset=utf-8", Encoding.UTF8.GetBytes(body));
    }

    public void Dispose()
    {
        _listener.Dispose();
        Dns.Dispose();
    }
}

/// <summary>Başka süreçlerin yaşam döngüsünü izlemek için küçük yardımcılar.</summary>
public static class ProcessWatch
{
    public const string RobloxProcessName = "RobloxPlayerBeta";

    public static bool IsRunning(int pid)
    {
        try { using var p = Process.GetProcessById(pid); return !p.HasExited; }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException) { return false; }
        catch (System.ComponentModel.Win32Exception) { return true; } // erişim yok ama süreç var
    }

    public static string? NameOf(int pid)
    {
        try { using var p = Process.GetProcessById(pid); return p.ProcessName; }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException) { return null; }
    }

    public static int[] FindByName(string name)
    {
        var found = Process.GetProcessesByName(name);
        var ids = found.Select(p => p.Id).ToArray();
        foreach (var p in found) p.Dispose();
        return ids;
    }

    public static async Task WaitForExitAsync(int pid)
    {
        try
        {
            using var p = Process.GetProcessById(pid);
            await p.WaitForExitAsync().ConfigureAwait(false);
        }
        catch (Exception e) when (e is ArgumentException or InvalidOperationException) { /* zaten kapanmış */ }
        catch (System.ComponentModel.Win32Exception)
        {
            // Süreç tanıtıcısı açılamadı (yetki); yoklayarak beklenir.
            while (IsRunning(pid)) await Task.Delay(500).ConfigureAwait(false);
        }
    }
}
