using Gecit.Engine;

namespace Gecit.App;

public enum RobloxState { Idle, Unavailable, Starting, RestartRequired, Launched, ProxyObserved, Bypass, Failed }

/// <summary>
/// Köprü tek bir Roblox sürecine aittir. Durdur/çıkış onu ölü bir portta bırakmaz, doğrudan aktarıma
/// geçirir. Sistem geneli ortam değişkeni değiştirilmez.
/// </summary>
public sealed class RobloxController
{
    private readonly string _executable;
    private readonly IAppLauncher _apps;
    private readonly RobloxLogReader _reader;
    private EngineController? _bridge;
    private int _pid;
    private bool _enabled;
    private int _lastRequests, _requestsBefore;

    public RobloxController(string executable, IAppLauncher apps)
    {
        _executable = executable;
        _apps = apps;
        _reader = new RobloxLogReader(apps.RobloxLogDirectory);
        Diagnostics = _reader.LatestSnapshot();
        _reader.BeginSession();
    }

    public RobloxState State { get; private set; }
    public string? Message { get; private set; }
    public List<RobloxDiagnostic> Diagnostics { get; private set; }
    /// <summary>Diagnostics önceki bir Roblox oturumuna mı ait?</summary>
    public bool Historical { get; private set; } = true;
    public event Action<RobloxDiagnostic>? Diagnosed;

    public string StateTitle => State switch
    {
        RobloxState.Idle => "Henüz açılmadı",
        RobloxState.Unavailable => "Kurulu bulunamadı",
        RobloxState.Starting => "Başlatılıyor",
        RobloxState.RestartRequired => "Yeniden açılmalı",
        RobloxState.Launched => "Açıldı, bağlantı bekleniyor",
        RobloxState.ProxyObserved => "Vexa Geçit'i kullanıyor",
        RobloxState.Bypass => "Normal ağ yolunda",
        _ => "Doğrulanamadı",
    };

    private bool ClientAlive => _pid != 0 && ProcessWatch.IsRunning(_pid);

    /// <summary>Roblox güncellenirken kendini yeniden başlatabilir; yeni süreç izlenmeye devam edilir.</summary>
    private bool AdoptSuccessor()
    {
        if (_pid == 0 || ClientAlive || _apps.RunningRoblox().FirstOrDefault() is not (var next and not 0)) return false;
        _pid = next;
        _requestsBefore = _lastRequests;
        if (_enabled) State = RobloxState.Launched;
        return true;
    }

    public async Task StartAsync(Strategy strategy, DohProvider provider, bool ipv6, CancellationToken ct)
    {
        AdoptSuccessor();
        Message = null;
        if (_bridge is { } existing && ClientAlive)
        {
            try
            {
                await existing.SetRobloxStrategyAsync(strategy);
                await existing.AttachNativeClientAsync(_pid);
                ct.ThrowIfCancellationRequested();
                await existing.SetNativeActiveAsync(true);
                _enabled = true;
                State = RobloxState.Launched;
            }
            catch (Exception e) when (!ct.IsCancellationRequested && EngineController.IsControlFailure(e))
            {
                State = RobloxState.Failed;
                Message = "Roblox köprüsü etkinleştirilemedi. Roblox'u kapatıp Vexa Geçit ile yeniden aç.";
            }
            return;
        }
        ReleaseBridge();
        if (!_apps.RobloxInstalled) { State = RobloxState.Unavailable; return; }
        // Çalışan bir sürecin ortam değişkenleri sonradan değiştirilemez.
        if (_apps.RunningRoblox().Length > 0)
        {
            State = RobloxState.RestartRequired;
            Message = "Roblox zaten açık. Roblox'u kapat (sağ alttaki bildirim alanında da duruyorsa oradan çık), sonra ana ekranda Aç'a bas.";
            return;
        }
        State = RobloxState.Starting;
        _reader.BeginSession();
        Diagnostics = [];
        Historical = false;
        _requestsBefore = _lastRequests = 0;
        var engine = new EngineController(_executable);
        try
        {
            await engine.StartAsync(new EngineOptions(strategy, provider, ipv6, Roblox: true, NativeBridge: true), ct);
            _pid = _apps.StartRoblox(engine.Port);
            _bridge = engine;
            _enabled = true;
            await engine.AttachNativeClientAsync(_pid);
            State = RobloxState.Launched;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            engine.Dispose();
            State = RobloxState.Idle;
            throw;
        }
        catch (Exception e) when (EngineController.IsControlFailure(e) || e is IOException or System.ComponentModel.Win32Exception or InvalidOperationException)
        {
            // Süreç hemen kapanıp yerine yenisini açmış olabilir (güncelleyici); köprü bu yüzden hemen kapatılmaz.
            if (_bridge is not null && _apps.RunningRoblox().Length > 0) { State = RobloxState.Launched; return; }
            engine.Dispose();
            _bridge = null;
            _pid = 0;
            _enabled = false;
            State = RobloxState.Failed;
            Message = "Roblox açılamadı. Roblox'u kapatıp yeniden dene.";
            Emit(new RobloxDiagnostic(RobloxStage.Launch, RobloxTransport.Process, RobloxCause.ConnectionFailed));
        }
    }

    /// <summary>Durdur ve çıkış: yeni bağlantılar normal ağ yoluna döner, Roblox açık kalır.</summary>
    public async Task<bool> DisableAsync()
    {
        _enabled = false;
        AdoptSuccessor();
        if (_bridge is null) { if (State != RobloxState.Unavailable) State = RobloxState.Idle; return true; }
        if (!ClientAlive) { ReleaseBridge(); State = RobloxState.Idle; return true; }
        try
        {
            await _bridge.SetNativeActiveAsync(false);
            State = RobloxState.Bypass;
            return true;
        }
        catch (Exception e) when (EngineController.IsControlFailure(e))
        {
            State = RobloxState.Failed;
            Message = "Roblox köprüsüne ulaşılamadı. Normal ağ yoluna dönmek için Roblox'u kapatıp yeniden aç.";
            return false;
        }
    }

    public async Task RefreshAsync()
    {
        foreach (var d in _reader.Poll()) Emit(d);
        if (_bridge is not { } bridge) return;
        if (AdoptSuccessor())
        {
            try { await bridge.AttachNativeClientAsync(_pid); }
            catch (Exception e) when (EngineController.IsControlFailure(e)) { }
        }
        if (!ClientAlive)
        {
            ReleaseBridge();
            State = RobloxState.Idle;
            return;
        }
        if (await bridge.HealthAsync() is { } health)
        {
            _lastRequests = health.NativeRequests;
            if (_enabled && _lastRequests > _requestsBefore) State = RobloxState.ProxyObserved;
        }
        else if (_enabled)
        {
            State = RobloxState.Failed;
            Message = "Roblox yerel köprüsü yanıt vermiyor.";
        }
    }

    /// <summary>Uygulamadan çıkarken: Roblox açıksa köprü süreci onunla birlikte yaşamaya devam eder.</summary>
    private void ReleaseBridge()
    {
        _bridge?.Dispose();
        _bridge = null;
        _pid = 0;
    }

    private void Emit(RobloxDiagnostic d)
    {
        if (d.SameAs(Diagnostics.LastOrDefault())) return;
        Diagnostics = [.. Diagnostics.Append(d).TakeLast(20)];
        Diagnosed?.Invoke(d);
    }
}
