using System.Diagnostics;
using System.Net;

namespace Gecit.Platform;

/// <summary>
/// Yalnızca geliştirme ve test: Windows dışında çalışır. Proxy ayarı bellekte tutulur, gerçek sistem
/// ayarlarına dokunulmaz; Discord ve Roblox açılmaz.
/// </summary>
public sealed class SimulatedPlatform(string dataDirectory) : IPlatform
{
    public string DataDirectory => dataDirectory;
    public string ExportDirectory => dataDirectory;
    public MemoryProxy Memory { get; } = new();
    public ISystemProxy Proxy => Memory;
    public SimulatedApps SimulatedApps { get; } = new(dataDirectory);
    public IAppLauncher Apps => SimulatedApps;
    public ILoginLauncher Login { get; } = new MemoryLogin();
    public void OpenUrl(Uri url) => Debug.WriteLine(url);
    public void RevealInFolder(string path) => Debug.WriteLine(path);

    private sealed class MemoryLogin : ILoginLauncher
    {
        public bool IsEnabled { get; private set; }
        public void Enable() => IsEnabled = true;
        public void Disable() => IsEnabled = false;
        public void UpdatePathIfMoved() { }
    }
}

public sealed class MemoryProxy : ISystemProxy
{
    public Dictionary<string, ProxyState> States { get; } = new() { [""] = new ProxyState(false, true, null) };
    public int Notifications { get; private set; }

    public IReadOnlyList<string> Connections() => [.. States.Keys];
    public ProxyState Read(string connection) => States.GetValueOrDefault(connection) ?? new ProxyState(false, true, null);
    public void Write(string connection, ProxyState state) => States[connection] = state;
    public void NotifyChanged() => Notifications++;
    public IWebProxy VerificationProxy() => new Scoped(this);

    /// <summary>PAC betiğinin yerine aynı kapsam kuralını uygular; ayar kapalıysa doğrudan gider.</summary>
    private sealed class Scoped(MemoryProxy owner) : IWebProxy
    {
        public ICredentials? Credentials { get; set; }
        public bool IsBypassed(Uri host) => GetProxy(host) is null;
        public Uri? GetProxy(Uri destination)
        {
            var state = owner.Read("");
            return state is { PacEnabled: true, PacUrl: { } url } && new ServiceScope(true, true).Matches(destination.Host)
                ? new Uri(new Uri(url).GetLeftPart(UriPartial.Authority)) : null;
        }
    }
}

public sealed class SimulatedApps(string root) : IAppLauncher
{
    public bool DiscordInstalled { get; set; } = true;
    public bool DiscordRunning { get; set; }
    public int? DiscordPort { get; private set; }
    public Task<bool> CloseDiscordAsync() { DiscordRunning = false; return Task.FromResult(true); }
    public void StartDiscord(int port) { DiscordRunning = true; DiscordPort = port; }
    public bool RobloxInstalled { get; set; }
    public string RobloxLogDirectory => Path.Combine(root, "roblox-logs");
    public int[] Running { get; set; } = [];
    public int[] RunningRoblox() => Running;
    public Func<int, int>? RobloxStarter { get; set; }
    public int StartRoblox(int bridgePort) => RobloxStarter?.Invoke(bridgePort) ?? throw new FileNotFoundException("Roblox bulunamadı.");
}
