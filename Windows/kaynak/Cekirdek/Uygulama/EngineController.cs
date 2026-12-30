using System.Diagnostics;
using System.Net;
using System.Net.Sockets;
using System.Text;
using Gecit.Engine;

namespace Gecit.App;

public sealed class EngineException(string message) : Exception(message);

public sealed record EngineOptions(Strategy Strategy, DohProvider Provider, bool IncludeIPv6 = false,
    bool Discord = true, bool Roblox = false, bool NativeBridge = false, string? LogFile = null);

/// <summary>Kullanıcı yetkisiyle çalışan motor sürecini başlatır ve gözetir.</summary>
public sealed class EngineController(string executable) : IDisposable
{
    private readonly Lock _gate = new();
    private readonly string _token = Guid.NewGuid().ToString("N");
    private readonly HttpClient _client = new(new SocketsHttpHandler { UseProxy = false, UseCookies = false }) { Timeout = TimeSpan.FromSeconds(3) };
    private readonly StringBuilder _errors = new();
    private Process? _process;

    public int Port { get; private set; } = GecitInfo.DefaultPort;

    /// <summary>Beklenmedik kapanışta (çökme, sonlandırma) çağrılır; Stop() sonrasında çağrılmaz. Herhangi bir iş parçacığından gelebilir.</summary>
    public event Action<int>? UnexpectedExit;

    public bool IsRunning { get { lock (_gate) return _process is { HasExited: false }; } }
    public string LastErrors { get { lock (_gate) return _errors.ToString().Trim(); } }

    public static bool IsPortFree(int port)
    {
        try
        {
            using var listener = new TcpListener(IPAddress.Loopback, port);
            if (OperatingSystem.IsWindows()) listener.ExclusiveAddressUse = true;
            listener.Start();
            return true;
        }
        catch (SocketException) { return false; }
    }

    /// <summary>Motoru başlatır ve READY satırını bekler.</summary>
    public async Task StartAsync(EngineOptions options, CancellationToken ct = default)
    {
        ct.ThrowIfCancellationRequested();
        Stop();
        var port = GecitInfo.AllowedPorts.Cast<int?>().FirstOrDefault(p => IsPortFree(p!.Value))
            ?? throw new EngineException($"{GecitInfo.DefaultPort}–{GecitInfo.LastPort} arasında boş port yok.");
        Port = port;

        var info = new ProcessStartInfo(executable)
        {
            UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true,
            StandardOutputEncoding = Encoding.UTF8, StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (var a in (string[])[EngineProgram.ModeArgument, "--port", $"{port}", "--strategy", options.Strategy.Id(),
                     "--doh", options.Provider.Id(), "--parent-pid", $"{Environment.ProcessId}"]) info.ArgumentList.Add(a);
        if (options.IncludeIPv6) info.ArgumentList.Add("--ipv6");
        if (!options.Discord) info.ArgumentList.Add("--no-discord");
        if (options.Roblox) info.ArgumentList.Add("--roblox");
        if (options.NativeBridge) info.ArgumentList.Add("--native-bridge");
        if (options.LogFile is { } log) { info.ArgumentList.Add("--log-file"); info.ArgumentList.Add(log); }
        info.Environment[EngineProgram.TokenVariable] = _token;

        var ready = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var process = new Process { StartInfo = info, EnableRaisingEvents = true };
        process.OutputDataReceived += (_, e) => { if (e.Data?.StartsWith("READY", StringComparison.Ordinal) == true) ready.TrySetResult(true); };
        process.ErrorDataReceived += (_, e) =>
        {
            if (e.Data is null) return;
            lock (_gate)
            {
                _errors.AppendLine(e.Data);
                if (_errors.Length > 600) _errors.Remove(0, _errors.Length - 600);
            }
        };
        process.Exited += (_, _) =>
        {
            ready.TrySetResult(false);
            bool unexpected;
            lock (_gate) unexpected = _process == process;
            if (unexpected && ready.Task is { IsCompletedSuccessfully: true, Result: true }) UnexpectedExit?.Invoke(process.ExitCode);
        };
        lock (_gate) { _errors.Clear(); _process = process; }
        try { process.Start(); }
        catch (System.ComponentModel.Win32Exception e)
        {
            lock (_gate) _process = null;
            throw new EngineException($"Motor başlatılamadı: {e.Message}");
        }
        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        bool ok;
        try { ok = await ready.Task.WaitAsync(TimeSpan.FromSeconds(15), ct); }
        catch (TimeoutException) { Stop(); throw new EngineException($"Motor zamanında hazır olmadı. {LastErrors}"); }
        catch (OperationCanceledException) { Stop(); throw; }
        if (!ok)
        {
            Stop();
            throw new EngineException($"Motor kapandı. {LastErrors}");
        }
    }

    /// <summary>Motorun kalıcı durumu yoktur; doğrudan sonlandırılabilir.</summary>
    public void Stop()
    {
        Process? process;
        lock (_gate) { process = _process; _process = null; }
        if (process is null) return;
        try
        {
            process.Kill();
            process.WaitForExit(1500);
        }
        catch (Exception e) when (e is InvalidOperationException or System.ComponentModel.Win32Exception) { /* zaten kapanmış */ }
        process.Dispose();
    }

    private async Task<byte[]> ControlAsync(string path)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, $"http://{GecitInfo.LoopbackHost}:{Port}{path}");
        request.Headers.Add("X-Gecit-Token", _token);
        using var response = await _client.SendAsync(request);
        if (response.StatusCode != HttpStatusCode.OK) throw new EngineException($"Motor yanıtı: HTTP {(int)response.StatusCode}");
        return await response.Content.ReadAsByteArrayAsync();
    }

    public async Task<EngineHealth?> HealthAsync()
    {
        try { return EngineHealth.FromJson(await ControlAsync("/health")); }
        catch (Exception e) when (IsControlFailure(e)) { return null; }
    }

    public static bool IsControlFailure(Exception e) =>
        e is EngineException or HttpRequestException or OperationCanceledException or System.Text.Json.JsonException;

    public Task SetStrategyAsync(Strategy s) => ControlAsync($"/strategy?name={s.Id()}");
    public Task SetRobloxStrategyAsync(Strategy s) => ControlAsync($"/roblox-strategy?name={s.Id()}");
    public Task SetNativeActiveAsync(bool active) => ControlAsync($"/native/active?enabled={(active ? 1 : 0)}");
    public Task AttachNativeClientAsync(int pid) => ControlAsync($"/native/client?pid={pid}");

    public async Task FlushDnsAsync()
    {
        try { await ControlAsync("/flush"); }
        catch (Exception e) when (IsControlFailure(e)) { }
    }

    public void Dispose()
    {
        Stop();
        _client.Dispose();
    }
}
