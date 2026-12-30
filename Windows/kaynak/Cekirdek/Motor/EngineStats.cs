using System.Text.Json;

namespace Gecit.Engine;

public sealed record EngineHealth
{
    public string Version { get; init; } = "";
    public int Pid { get; init; }
    public string Strategy { get; init; } = "";
    public string? RobloxStrategy { get; init; }
    public bool? NativeEnabled { get; init; }
    public int NativeRequests { get; init; }
    public Dictionary<string, int> NativeStages { get; init; } = [];
    public string Doh { get; init; } = "";
    public long Uptime { get; init; }
    public int Active { get; init; }
    public int Total { get; init; }
    public int Failed { get; init; }
    public int Desynced { get; init; }
    public long BytesUp { get; init; }
    public long BytesDown { get; init; }
    public int DnsOk { get; init; }
    public int DnsFail { get; init; }
    public string? LastError { get; init; }

    public byte[] ToJson() => JsonSerializer.SerializeToUtf8Bytes(this, JsonSerializerOptions.Web);
    public static EngineHealth? FromJson(byte[] data) => JsonSerializer.Deserialize<EngineHealth>(data, JsonSerializerOptions.Web);
}

/// <summary>Yalnızca sayaçlar; ileti içeriği tutulmaz.</summary>
public sealed class EngineStats
{
    private readonly Lock _gate = new();
    private readonly long _started = Environment.TickCount64;
    private readonly Dictionary<string, int> _stages = [];
    private int _active, _total, _failed, _desynced, _dnsOk, _dnsFail, _nativeRequests;
    private long _up, _down;
    private string? _lastError;

    public void Opened() { lock (_gate) { _active++; _total++; } }
    public void Closed() { lock (_gate) _active--; }
    public void Failure(string message) { lock (_gate) { _failed++; _lastError = message; } }
    public void Desynced() { lock (_gate) _desynced++; }
    public void Up(long n) { lock (_gate) _up += n; }
    public void Down(long n) { lock (_gate) _down += n; }
    public void DnsResolved() { lock (_gate) _dnsOk++; }
    public void DnsFailed() { lock (_gate) _dnsFail++; }
    public void NativeRequest(RobloxStage stage)
    {
        lock (_gate) { _nativeRequests++; _stages[stage.ToString()] = _stages.GetValueOrDefault(stage.ToString()) + 1; }
    }

    public EngineHealth Snapshot(Strategy strategy, DohProvider provider, Strategy? roblox, bool? nativeEnabled)
    {
        lock (_gate)
        {
            return new EngineHealth
            {
                Version = GecitInfo.AppVersion, Pid = Environment.ProcessId, Strategy = strategy.Id(),
                RobloxStrategy = roblox?.Id(), NativeEnabled = nativeEnabled, NativeRequests = _nativeRequests,
                NativeStages = new(_stages), Doh = provider.Id(), Uptime = (Environment.TickCount64 - _started) / 1000,
                Active = _active, Total = _total, Failed = _failed, Desynced = _desynced, BytesUp = _up, BytesDown = _down,
                DnsOk = _dnsOk, DnsFail = _dnsFail, LastError = _lastError,
            };
        }
    }
}
