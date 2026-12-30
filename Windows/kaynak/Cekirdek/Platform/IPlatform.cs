using System.Diagnostics;
using System.Net;

namespace Gecit.Platform;

/// <summary>İşletim sistemine bağlı her şey bu arayüzün arkasındadır.</summary>
public interface IPlatform
{
    /// <summary>Ayarlar, günlükler ve proxy yedeği (Windows: %LOCALAPPDATA%\Vexa Gecit).</summary>
    string DataDirectory { get; }
    /// <summary>Tanılama dosyasının yazıldığı yer (Windows: Masaüstü).</summary>
    string ExportDirectory { get; }
    ISystemProxy Proxy { get; }
    IAppLauncher Apps { get; }
    ILoginLauncher Login { get; }
    void OpenUrl(Uri url);
    void RevealInFolder(string path);
}

/// <summary>
/// Tek bir bağlantının PAC'e ilişkin ayarı. Elle girilen proxy ve istisna listesi okunmaz, değiştirilmez.
/// </summary>
public sealed record ProxyState(bool PacEnabled, bool AutoDetect, string? PacUrl);

public interface ISystemProxy
{
    /// <summary>Ayarı olan bağlantılar. Boş ad yerel ağdır (LAN); diğerleri çevirmeli/VPN bağlantılarıdır.</summary>
    IReadOnlyList<string> Connections();
    ProxyState Read(string connection);
    void Write(string connection, ProxyState state);
    /// <summary>Açık programlara ayarın değiştiğini bildirir.</summary>
    void NotifyChanged();
    /// <summary>Sistem ayarını (PAC dahil) programların gördüğü gibi uygulayan proxy; doğrulama bununla yapılır.</summary>
    IWebProxy VerificationProxy();
}

public interface IAppLauncher
{
    bool DiscordInstalled { get; }
    bool DiscordRunning { get; }
    /// <summary>Discord'u kapatır (onay arayüzde alınır). Tamamen kapandıysa true.</summary>
    Task<bool> CloseDiscordAsync();
    void StartDiscord(int port);
    bool RobloxInstalled { get; }
    string RobloxLogDirectory { get; }
    int[] RunningRoblox();
    /// <summary>Roblox Player'ı köprü portuyla açar; süreç kimliğini döndürür.</summary>
    int StartRoblox(int bridgePort);
}

public interface ILoginLauncher
{
    bool IsEnabled { get; }
    void Enable();
    void Disable();
    /// <summary>Uygulama başka klasöre taşındıysa açılış kaydını günceller.</summary>
    void UpdatePathIfMoved();
}

/// <summary>Alt süreç başlatma: ortam değişkenleri yalnızca o sürece verilir.</summary>
public static class Launcher
{
    public static int Start(string executable, IEnumerable<string> arguments, IReadOnlyDictionary<string, string> environment)
    {
        var info = new ProcessStartInfo(executable) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(executable) };
        foreach (var a in arguments) info.ArgumentList.Add(a);
        foreach (var (key, value) in environment) info.Environment[key] = value;
        using var process = Process.Start(info) ?? throw new InvalidOperationException("Süreç başlatılamadı.");
        return process.Id;
    }
}
