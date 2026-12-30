using System.Text.Json;

namespace Gecit.App;

/// <summary>Kullanıcı ayarları; DataDirectory içindeki ayarlar.json dosyasında tutulur.</summary>
public sealed class Settings
{
    private string? _path;

    public bool DiscordEnabled { get; set; } = true;
    public bool RobloxEnabled { get; set; } = true;
    public bool AutoProfile { get; set; } = true;
    public string ManualStrategy { get; set; } = Strategy.TlsRecordSni.Id();
    public string Provider { get; set; } = DohProvider.Cloudflare.Id();
    public bool VerboseLog { get; set; }
    public bool CheckUpdates { get; set; } = true;
    public DateTime? LastUpdateCheck { get; set; }
    public string? SkippedVersion { get; set; }
    /// <summary>"Kapatınca tepside çalışmaya devam eder" bilgisi bir kez gösterilir.</summary>
    public bool TrayHintShown { get; set; }
    /// <summary>Ağ anahtarı -> çalışan profil. Bu bilgisayardan dışarı çıkmaz.</summary>
    public Dictionary<string, string> Profiles { get; set; } = [];

    public static Settings Load(string path)
    {
        Settings? settings = null;
        try { settings = JsonSerializer.Deserialize<Settings>(File.ReadAllBytes(path)); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { /* ilk açılış ya da bozuk dosya */ }
        settings ??= new Settings();
        settings.Profiles ??= [];
        settings._path = path;
        return settings;
    }

    public void Save()
    {
        if (_path is null) return;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
            AtomicFile.Write(_path, JsonSerializer.SerializeToUtf8Bytes(this, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { /* ayar kaydı bağlantıyı bozmasın */ }
    }

    public Strategy? LastGood(string network) => StrategyInfo.Parse(Profiles.GetValueOrDefault(network));
    public void Remember(Strategy s, string network) { Profiles[network] = s.Id(); Save(); }
    public void Forget(string network) { if (Profiles.Remove(network)) Save(); }
}
