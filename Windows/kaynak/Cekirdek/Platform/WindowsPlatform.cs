using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.Versioning;
using Microsoft.Win32;

namespace Gecit.Platform;

[SupportedOSPlatform("windows")]
public sealed class WindowsPlatform : IPlatform
{
    public WindowsPlatform()
    {
        DataDirectory = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Vexa Gecit");
        ExportDirectory = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory) is { Length: > 0 } d ? d : DataDirectory;
    }

    public string DataDirectory { get; }
    public string ExportDirectory { get; }
    public ISystemProxy Proxy { get; } = new WindowsProxy();
    public IAppLauncher Apps { get; } = new WindowsApps();
    public ILoginLauncher Login { get; } = new WindowsLogin();

    public void OpenUrl(Uri url) => Process.Start(new ProcessStartInfo(url.AbsoluteUri) { UseShellExecute = true })?.Dispose();

    public void RevealInFolder(string path)
    {
        // explorer.exe /select için yol tırnak içinde tek parça verilmelidir.
        var arguments = File.Exists(path) ? $"/select,\"{path}\"" : $"\"{path}\"";
        Process.Start(new ProcessStartInfo(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows), "explorer.exe"), arguments))?.Dispose();
    }
}

[SupportedOSPlatform("windows")]
public sealed class WindowsApps : IAppLauncher
{
    private static string Local(params string[] parts) =>
        Path.Combine([Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), .. parts]);

    // ---- Discord ----

    /// <summary>
    /// Discord %LOCALAPPDATA%\Discord\app-1.0.xxxx altındadır. En yeni sürüm klasöründeki Discord.exe
    /// doğrudan açılır; böylece PAC adresi ve ortam değişkenleri ona kesin olarak ulaşır.
    /// </summary>
    private static string? DiscordPath() => NewestVersion(Local("Discord"), "app-", "Discord.exe");

    public bool DiscordInstalled => DiscordPath() is not null;
    public bool DiscordRunning => ProcessesUnder(Local("Discord"), "Discord").Count > 0;

    public async Task<bool> CloseDiscordAsync()
    {
        // Pencereyi kapatmak Discord'u yalnızca tepsiye indirir; tamamen kapanması için süreçler sonlandırılır.
        foreach (var p in ProcessesUnder(Local("Discord"), "Discord"))
        {
            try { p.Kill(entireProcessTree: true); }
            catch (Exception e) when (e is Win32Exception or InvalidOperationException or AggregateException) { }
            p.Dispose();
        }
        for (var i = 0; i < 50 && DiscordRunning; i++) await Task.Delay(100);
        return !DiscordRunning;
    }

    public void StartDiscord(int port) =>
        Launcher.Start(DiscordPath() ?? throw new FileNotFoundException("Discord bulunamadı."),
            [ProcessProxy.DiscordArgument(port)], ProcessProxy.Environment(port));

    // ---- Roblox ----

    private static string? RobloxPath()
    {
        const string exe = Engine.ProcessWatch.RobloxProcessName + ".exe";
        return NewestVersion(Local("Roblox", "Versions"), "version-", exe)
            ?? NewestVersion(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86), "Roblox", "Versions"), "version-", exe);
    }

    public bool RobloxInstalled => RobloxPath() is not null;
    public string RobloxLogDirectory => Local("Roblox", "logs");
    public int[] RunningRoblox() => Engine.ProcessWatch.FindByName(Engine.ProcessWatch.RobloxProcessName);

    public int StartRoblox(int bridgePort) =>
        Launcher.Start(RobloxPath() ?? throw new FileNotFoundException("Roblox bulunamadı."), [], ProcessProxy.Environment(bridgePort));

    /// <summary>"app-1.0.9200" gibi klasörler sürüme, sürüm okunamıyorsa dosya tarihine göre sıralanır.</summary>
    public static string? NewestVersion(string root, string prefix, string executable)
    {
        try
        {
            return new DirectoryInfo(root).EnumerateDirectories(prefix + "*")
                .Select(d => (Folder: d, File: new FileInfo(Path.Combine(d.FullName, executable))))
                .Where(x => x.File.Exists)
                .OrderByDescending(x => Version.TryParse(x.Folder.Name[prefix.Length..], out var v) ? v : new Version(0, 0))
                .ThenByDescending(x => x.File.LastWriteTimeUtc)
                .FirstOrDefault().File?.FullName;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { return null; }
    }

    /// <summary>Adı tutan ama başka klasörden çalışan süreçlere dokunulmaz.</summary>
    private static List<Process> ProcessesUnder(string folder, string name)
    {
        var root = folder.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        var result = new List<Process>();
        foreach (var p in Process.GetProcessesByName(name))
        {
            string? path = null;
            try { path = p.MainModule?.FileName; }
            catch (Exception e) when (e is Win32Exception or InvalidOperationException) { }
            if (path?.StartsWith(root, StringComparison.OrdinalIgnoreCase) == true) result.Add(p);
            else p.Dispose();
        }
        return result;
    }
}

/// <summary>"Windows açılınca başlat": kullanıcının kendi Run kaydı; yönetici izni gerekmez.</summary>
[SupportedOSPlatform("windows")]
public sealed class WindowsLogin : ILoginLauncher
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    /// <summary>Görev Yöneticisi › Başlangıç'tan kapatılan öğeler burada tutulur (ilk bayt tekse kapalı).</summary>
    private const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string ValueName = "VexaGecit";

    private static string Command => $"\"{Environment.ProcessPath}\"";

    public bool IsEnabled
    {
        get
        {
            using var run = Registry.CurrentUser.OpenSubKey(RunKey);
            if (run?.GetValue(ValueName) is null) return false;
            using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey);
            return approved?.GetValue(ValueName) is not byte[] { Length: > 0 } state || (state[0] & 1) == 0;
        }
    }

    public void Enable()
    {
        using (var run = Registry.CurrentUser.CreateSubKey(RunKey)) run.SetValue(ValueName, Command, RegistryValueKind.String);
        using var approved = Registry.CurrentUser.OpenSubKey(ApprovedKey, writable: true);
        approved?.DeleteValue(ValueName, throwOnMissingValue: false);
    }

    public void Disable()
    {
        using var run = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
        run?.DeleteValue(ValueName, throwOnMissingValue: false);
    }

    public void UpdatePathIfMoved()
    {
        using var run = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
        if (run?.GetValue(ValueName) is string old && old != Command) run.SetValue(ValueName, Command, RegistryValueKind.String);
    }
}
