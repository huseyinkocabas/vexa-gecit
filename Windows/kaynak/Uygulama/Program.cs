using System.IO.Pipes;
using System.Runtime.InteropServices;
using Avalonia;
using Gecit.App;
using Gecit.Engine;
using Gecit.Platform;

namespace Gecit.Arayuz;

internal static class Program
{
    public static string? PreviewFolder { get; private set; }
    public static string? DriveFolder { get; private set; }
    public static IPlatform? LastPlatform { get; private set; }
    public static TekKopya? Instance { get; private set; }

    /// <summary>
    /// Tek .exe'nin kipleri: bağımsız değişkensiz arayüz; --motor yerel motor süreci; --onar proxy ayarını
    /// arayüzsüz geri alır; --oz-denetim [dosya] bu bilgisayara özgü kısımları denetler.
    /// </summary>
    [STAThread]
    public static int Main(string[] args)
    {
        switch (args)
        {
            case [EngineProgram.ModeArgument, ..]:
                return EngineProgram.RunAsync(args[1..], port => CreateProxyManager(CreatePlatform()).Restore(port)).GetAwaiter().GetResult();
            case ["--onar"]:
                try { CreateProxyManager(CreatePlatform()).Restore(); return 0; }
                catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
            case ["--oz-denetim", ..]:
                return CheckSelf(args.ElementAtOrDefault(1) ?? "oz-denetim.txt");
#if DEBUG
            case ["--onizleme", var folder]:
                PreviewFolder = folder;
                break;
            case ["--deneme", var folder]:
                DriveFolder = folder;
                break;
#endif
        }
        if (PreviewFolder is null)
        {
            Instance = new TekKopya();
            if (!Instance.IsFirst) { Instance.ShowFirst(); return 0; }
        }
        AppDomain.CurrentDomain.UnhandledException += (_, e) => WriteCrash(CreatePlatform(), e.ExceptionObject as Exception);
        try { return AppBuilder.Configure<Uygulama>().UsePlatformDetect()
            .With(new Avalonia.Media.FontManagerOptions { DefaultFamilyName = OperatingSystem.IsWindows() ? "Segoe UI" : "Arial" }).StartWithClassicDesktopLifetime(args); }
        finally { Instance?.Dispose(); }
    }

    public static IPlatform CreatePlatform() => LastPlatform ??= OperatingSystem.IsWindows() ? new WindowsPlatform()
        // Windows dışında yalnızca geliştirme: gerçek ayarlara dokunmayan benzetim.
        : new SimulatedPlatform(Environment.GetEnvironmentVariable("GECIT_VERI") ?? Path.Combine(Path.GetTempPath(), "vexa-gecit-gelistirme"));

    private static ProxyManager CreateProxyManager(IPlatform platform) => new(platform.Proxy, AppModel.ProxyJournalPath(platform));

    private static int CheckSelf(string output)
    {
        var platform = CreatePlatform();
        var proxy = CreateProxyManager(platform);
        // Geçit açıkken proxy ayarına dokunulmaz.
        var report = SelfCheck.Run(platform, proxy, changeProxy: !proxy.IsActive());
        File.WriteAllText(output, DiagnosticsExport.Redact(report), System.Text.Encoding.UTF8);
        return report.Contains("[HATA]", StringComparison.Ordinal) ? 1 : 0;
    }

    public static void WriteCrash(IPlatform platform, Exception? e)
    {
        try
        {
            var folder = Path.Combine(platform.DataDirectory, "gunluk");
            Directory.CreateDirectory(folder);
            File.AppendAllText(Path.Combine(folder, "cokme.log"), $"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {GecitInfo.AppVersion}\n{e}\n\n");
        }
        catch (Exception x) when (x is IOException or UnauthorizedAccessException) { }
    }
}

/// <summary>Aynı anda tek pencere: ikinci kez açılınca ilk kopya öne gelir.</summary>
internal sealed class TekKopya : IDisposable
{
    private readonly Mutex _mutex;
    private readonly string _pipe;
    private readonly CancellationTokenSource _stop = new();
    public bool IsFirst { get; }

    public TekKopya()
    {
        using var self = System.Diagnostics.Process.GetCurrentProcess();
        _pipe = $"VexaGecit-{self.SessionId}";
        _mutex = new Mutex(false, @"Local\VexaGecit", out _);
        try { IsFirst = _mutex.WaitOne(0); }
        catch (AbandonedMutexException) { IsFirst = true; }
    }

    public void ShowFirst()
    {
        // Windows, öne gelme iznini yalnızca kullanıcının az önce açtığı süreçten devralır.
        if (OperatingSystem.IsWindows()) AllowSetForegroundWindow(-1);
        try
        {
            using var client = new NamedPipeClientStream(".", _pipe, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            client.Connect(2000);
        }
        catch (Exception e) when (e is TimeoutException or IOException or UnauthorizedAccessException) { }
    }

    public void Listen(Action show) => _ = Task.Run(async () =>
    {
        while (!_stop.IsCancellationRequested)
        {
            try
            {
                await using var server = new NamedPipeServerStream(_pipe, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await server.WaitForConnectionAsync(_stop.Token);
                show();
            }
            catch (OperationCanceledException) { return; }
            catch (IOException) { await Task.Delay(500); }
        }
    });

    public void Dispose()
    {
        _stop.Cancel();
        _mutex.Dispose();
    }

    [DllImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool AllowSetForegroundWindow(int processId);
}
