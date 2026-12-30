using System.Globalization;
using System.Net.Sockets;

namespace Gecit.Engine;

/// <summary>
/// Motor süreci: uygulamanın kendi .exe'si <c>--motor</c> ile başlatılır. Kullanıcı yetkisiyle çalışır,
/// yönetici izni istemez.
/// </summary>
public static class EngineProgram
{
    public const string ModeArgument = "--motor";
    public const string TokenVariable = "GECIT_TOKEN";

    /// <param name="args">ModeArgument'tan sonraki bağımsız değişkenler.</param>
    /// <param name="ownerDied">Sahip uygulama beklenmedik biçimde kapanınca, motorun portuyla çağrılır (proxy ayarını geri alır).</param>
    public static async Task<int> RunAsync(string[] args, Action<int> ownerDied)
    {
        // Penceresiz bir Windows programının hata çıktısı varsayılan olarak UTF-8 değildir; sahip uygulama UTF-8 okur.
        Console.SetError(new StreamWriter(Console.OpenStandardError(), new System.Text.UTF8Encoding(false)) { AutoFlush = true });
        var config = new EngineConfig { Token = Environment.GetEnvironmentVariable(TokenVariable) ?? Guid.NewGuid().ToString("N") };
        // Anahtar, motorun başlatabileceği başka süreçlere geçmesin.
        Environment.SetEnvironmentVariable(TokenVariable, null);
        int? parent = null;
        string? logFile = null;
        try
        {
            for (var i = 0; i < args.Length; i++)
            {
                string Value() => ++i < args.Length ? args[i] : throw new FormatException("değer eksik");
                switch (args[i])
                {
                    case "--port": config = config with { Port = ushort.Parse(Value(), CultureInfo.InvariantCulture) }; break;
                    case "--strategy": config = config with { Strategy = StrategyInfo.Parse(Value()) ?? throw new FormatException("yöntem") }; break;
                    case "--doh": config = config with { Provider = StrategyInfo.ParseProvider(Value()) ?? throw new FormatException("sağlayıcı") }; break;
                    case "--ipv6": config = config with { IncludeIPv6 = true }; break;
                    case "--roblox": config = config with { Scope = config.Scope with { RobloxEnabled = true } }; break;
                    case "--no-discord": config = config with { Scope = config.Scope with { DiscordEnabled = false } }; break;
                    case "--native-bridge": config = config with { NativeBridge = true, Scope = config.Scope with { RobloxEnabled = true } }; break;
                    case "--allow-any-host": config = config with { AllowAnyHost = true }; break;
                    case "--parent-pid": parent = int.Parse(Value(), CultureInfo.InvariantCulture); break;
                    case "--log-file": logFile = Value(); break;
                    default: throw new FormatException("bilinmeyen seçenek: " + args[i]);
                }
            }
        }
        catch (Exception e) when (e is FormatException or OverflowException)
        {
            EngineLog.Warn("geçersiz seçenek: " + e.Message);
            return 2;
        }

        using var log = new EngineLog(logFile);
        using var server = new ProxyServer(config, log);
        try { server.Start(); }
        catch (SocketException e)
        {
            EngineLog.Warn($"dinleyici başlatılamadı: {e.SocketErrorCode}");
            return 3;
        }

        if (parent is { } owner)
        {
            if (config.NativeBridge) _ = Task.Run(() => server.WatchNativeOwnerAsync(owner));
            else _ = Task.Run(async () =>
            {
                await ProcessWatch.WaitForExitAsync(owner).ConfigureAwait(false);
                ownerDied(config.Port);
                Environment.Exit(0);
            });
        }
        Console.Out.WriteLine($"READY port={config.Port} strategy={config.Strategy.Id()} pid={Environment.ProcessId}");
        Console.Out.Flush();
        await server.AcceptLoopAsync().ConfigureAwait(false);
        return 0;
    }
}
