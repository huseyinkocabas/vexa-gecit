using System.ComponentModel;
using System.Net.NetworkInformation;
using Gecit.Engine;

namespace Gecit.App;

/// <summary>
/// Motoru, sistem proxy'sini, doğrulamayı ve kendini toparlamayı yönetir. Bütün üyeler oluşturulduğu
/// iş parçacığından (arayüz) kullanılır; arka plandan gelen olaylar oraya aktarılır.
/// </summary>
public sealed class AppModel
{
    private readonly SynchronizationContext _context;
    private readonly IPlatform _platform;
    private readonly ProxyManager _proxy;
    private readonly string _executable;
    private readonly EngineController _engine;
    private readonly List<DateTime> _crashes = [];

    private Task? _operation;
    private CancellationTokenSource? _operationCancel;
    private CancellationTokenSource? _timers;
    private CancellationTokenSource? _scanCancel;
    private Task? _scanTask;
    private NetworkIdentity _network = NetworkIdentity.Current();
    private int _reapplied;
    private bool _quitting, _reevaluating;

    public AppModel(IPlatform platform, string executable, bool sideEffects = true)
    {
        _context = SynchronizationContext.Current ?? throw new InvalidOperationException("AppModel arayüz iş parçacığında oluşturulmalı.");
        _platform = platform;
        _executable = executable;
        _proxy = new ProxyManager(platform.Proxy, ProxyJournalPath(platform));
        _engine = new EngineController(executable);
        Settings = Settings.Load(Path.Combine(platform.DataDirectory, "ayarlar.json"));
        Log = new AppLog(Path.Combine(platform.DataDirectory, "gunluk"));
        Roblox = new RobloxController(executable, platform.Apps);
        // sideEffects: false yalnızca arayüz önizlemesi içindir; hiçbir işlem başlatılmaz.
        if (!sideEffects) return;

        Log.Write($"Vexa Geçit {GecitInfo.AppVersion} başladı, pid={Environment.ProcessId}, {Environment.OSVersion.VersionString}");
        Roblox.Diagnosed += d => Log.Write(d.SafeLogLine);
        _engine.UnexpectedExit += code => _context.Post(_ => EngineCrashed(code), null);
        NetworkChange.NetworkAddressChanged += OnNetworkAddressChanged;
        try { platform.Login.UpdatePathIfMoved(); }
        catch (Exception e) { Log.Write($"açılış kaydı güncellenemedi: {e.Message}"); }
        RecoverLeftovers();
        _ = UpdateLoopAsync();
    }

    public static string ProxyJournalPath(IPlatform platform) => Path.Combine(platform.DataDirectory, "proxy-yedek.json");

    /// <summary>Arayüzün kendini yenilemesi gerektiğinde çağrılır.</summary>
    public event Action? Changed;
    public void NotifyChanged() => Changed?.Invoke();

    public Settings Settings { get; }
    public AppLog Log { get; }
    public RobloxController Roblox { get; }
    public ConnectionState State { get; internal set; } = ConnectionState.Off;
    public VerificationReport? Report { get; internal set; }
    public Strategy? ActiveStrategy { get; internal set; }
    public Strategy? ActiveRobloxStrategy { get; private set; }
    public EngineHealth? Health { get; internal set; }
    public IReadOnlyList<ProfileTrial> Trials { get; internal set; } = [];
    public string? Note { get; internal set; }
    public DateTime? ConnectedSince { get; internal set; }
    public bool LaunchingDiscord { get; private set; }
    public bool DiscordInstalled => _platform.Apps.DiscordInstalled;
    public bool DiscordRunning => _platform.Apps.DiscordRunning;
    public bool RobloxInstalled => _platform.Apps.RobloxInstalled;
    public bool HasService => Settings.DiscordEnabled || Settings.RobloxEnabled;
    public int EnginePort => _engine.Port;
    /// <summary>Başlat, Durdur ya da ölçüm gibi bir iş sürüyor mu?</summary>
    public Task? CurrentOperation => _operation;

    private DohProvider Provider => StrategyInfo.ParseProvider(Settings.Provider) ?? DohProvider.Cloudflare;
    private Strategy Manual => StrategyInfo.Parse(Settings.ManualStrategy) ?? Strategy.TlsRecordSni;

    private void Send(StateEvent e)
    {
        var old = State;
        State = StateMachine.Reduce(State, e);
        if (old != State) Log.Write($"durum: {old.Title} -> {State.Title} [{e.Kind}{(State.Reason is { } r ? ": " + r : "")}]");
        NotifyChanged();
    }

    /// <summary>Aynı anda tek bir iş yürür. after verilirse önce o işin (iptal edilmiş olsa da) bitmesi beklenir.</summary>
    private void Run(Func<CancellationToken, Task> body, Task? after = null)
    {
        var cancel = new CancellationTokenSource();
        _operationCancel = cancel;
        _operation = Wrap();

        async Task Wrap()
        {
            await Task.Yield();
            try
            {
                if (after is not null) await after;
                await body(cancel.Token);
            }
            catch (OperationCanceledException) when (cancel.IsCancellationRequested) { /* Durdur, bu işin bitmesini bekleyip ayarları geri alır */ }
            catch (Exception e)
            {
                Log.Write($"beklenmeyen hata: {e}");
                await FailAsync(e.Message);
            }
            finally
            {
                if (_operationCancel == cancel) { _operation = null; _operationCancel = null; }
                NotifyChanged();
            }
        }
    }

    // ---- Başlat / Durdur ----

    public void Toggle() { if (State.IsActive) Stop(); else Start(); }

    public void Start()
    {
        if (_quitting || State.IsActive || _operation is not null) return;
        if (!HasService) { Note = "En az bir hizmet seç."; NotifyChanged(); return; }
        Note = null;
        Report = null;
        _reapplied = 0;
        Send(EventKind.StartRequested);
        Run(StartAsync);
    }

    private EngineOptions Options(Strategy s) => new(s, Provider, _network.HasGlobalIPv6, Settings.DiscordEnabled, Settings.RobloxEnabled,
        LogFile: Settings.VerboseLog ? Log.EnginePath : null);

    private async Task StartAsync(CancellationToken ct)
    {
        try
        {
            _network = NetworkIdentity.Current();
            var initial = Settings.AutoProfile ? Settings.LastGood(_network.Key) ?? StrategyInfo.AutoOrder[0] : Manual;
            await _engine.StartAsync(Options(initial), ct);
            Send(EventKind.EngineReady);
            ActiveStrategy = initial;
            Send(EventKind.VerificationStarted);

            // Sistem ayarına dokunmadan önce motor yolunun çalıştığı kanıtlanır.
            var chosen = await SelectProfilesAsync(initial, ct);
            _proxy.Apply(_engine.Port);
            Log.Write($"PAC etkin, port {_engine.Port}, profil {chosen.Id()}");
            StartTimers();
            await WarmUpAsync(ct);
            if (Settings.RobloxEnabled) await Roblox.StartAsync(ActiveRobloxStrategy ?? chosen, Provider, _network.HasGlobalIPv6, ct);
            await VerifyAsync(3, ct);
        }
        catch (Exception e) when (!ct.IsCancellationRequested && IsExpected(e))
        {
            Log.Write($"başlatma hatası: {e.Message}");
            await FailAsync(e.Message);
        }
    }

    private static bool IsExpected(Exception e) =>
        EngineController.IsControlFailure(e) || e is Win32Exception or IOException or UnauthorizedAccessException;

    /// <summary>PAC değişince ilk istek betiğin yüklenmesini bekler; ölçüm kararlı durumu göstersin diye bir ısınma isteği yapılır.</summary>
    private async Task WarmUpAsync(CancellationToken ct)
    {
        using var client = Verifier.CreateClient(_platform.Proxy.VerificationProxy(), TimeSpan.FromSeconds(10));
        var ok = false;
        try
        {
            using var r = await client.GetAsync(Settings.DiscordEnabled ? Verifier.ApiUrl : Verifier.RobloxBootstrapUrl, ct);
            ok = true;
        }
        catch (Exception e) when (!ct.IsCancellationRequested && e is HttpRequestException or OperationCanceledException) { ct.ThrowIfCancellationRequested(); }
        Log.Write($"sistem PAC ısınma isteği: {(ok ? "ok" : "başarısız")}");
    }

    private async Task<Strategy> SelectProfilesAsync(Strategy initial, CancellationToken ct)
    {
        // Discord kapalıysa Discord profili denenmez; Roblox kendi profilini seçer.
        var chosen = initial;
        if (Settings.DiscordEnabled) chosen = await SelectDiscordAsync(initial, ct);
        else Trials = [];
        ActiveStrategy = Settings.DiscordEnabled ? chosen : null;
        if (Settings.RobloxEnabled) await SelectRobloxAsync(chosen, ct);
        ct.ThrowIfCancellationRequested();
        return chosen;
    }

    /// <summary>Profilleri tek tek, yalnızca motor üzerinden dener.</summary>
    private async Task<Strategy> SelectDiscordAsync(Strategy initial, CancellationToken ct)
    {
        async Task<ProfileTrial> TryAsync(Strategy s)
        {
            var trial = new ProfileTrial(s, new VerificationReport(await Verifier.ThroughEngine(_engine.Port).DiscordAsync(ct)));
            Log.Write($"profil {s.Id()} (motor yolu): {trial.Report.LogLine}");
            Trials = [.. Trials, trial];
            NotifyChanged();
            return trial;
        }

        Trials = [];
        var first = await TryAsync(initial);
        if (first.FullyPassed || !Settings.AutoProfile)
        {
            if (first.FullyPassed && Settings.AutoProfile) Settings.Remember(initial, _network.Key);
            return initial;
        }
        foreach (var s in StrategyInfo.AutoOrder.Where(s => s != initial))
        {
            await _engine.SetStrategyAsync(s);
            await _engine.FlushDnsAsync();
            await TryAsync(s);
        }
        if (ProfileSelector.Choose(Trials) is { } best)
        {
            await _engine.SetStrategyAsync(best);
            Settings.Remember(best, _network.Key);
            return best;
        }
        // Hiçbiri tam çalışmadı: çalışan kısım yine kullanılsın.
        var partial = Trials.MaxBy(t => t.PassedCount)!;
        if (partial.PassedCount > 0)
        {
            await _engine.SetStrategyAsync(partial.Strategy);
            Note = "Hiçbir profil tüm kontrolleri geçmedi; en iyi sonuç veren kullanılıyor.";
            return partial.Strategy;
        }
        Settings.Forget(_network.Key);
        if (!Settings.RobloxEnabled)
            throw new EngineException("Hiçbir profil Discord'a ulaşamadı. İnternet bağlantını denetle; sorun sürerse Ayarlar › Ağımı Tara engelin türünü gösterir.");
        await _engine.SetStrategyAsync(initial);
        Note = "Discord testleri başarısız; Roblox ayrı deneniyor.";
        return initial;
    }

    /// <summary>Roblox denemeleri Discord'un çalışan profilini ve kaydını değiştirmez.</summary>
    private async Task SelectRobloxAsync(Strategy initial, CancellationToken ct)
    {
        var (best, bestCount) = (initial, -1);
        foreach (var s in Settings.AutoProfile ? StrategyInfo.AutoOrder.Prepend(initial).Distinct() : [initial])
        {
            await _engine.SetRobloxStrategyAsync(s);
            var checks = await Verifier.ThroughEngine(_engine.Port).RobloxAsync(ct);
            var count = checks.Count(c => c.Ok);
            Log.Write($"Roblox profil {s.Id()} (motor yolu): {new VerificationReport(checks).LogLine}");
            if (count > bestCount) (best, bestCount) = (s, count);
            if (count == Checks.Roblox.Length) break;
        }
        await _engine.SetRobloxStrategyAsync(best);
        ActiveRobloxStrategy = best;
    }

    public void Stop()
    {
        if (!State.IsActive || State.Kind == StateKind.Stopping) return;
        var pending = _operation;
        _operationCancel?.Cancel();
        Send(EventKind.StopRequested);
        Run(async _ =>
        {
            if (await TearDownAsync()) Send(EventKind.Stopped);
            else SetFailed("Ağ ayarları geri alınamadı. Tanılama'daki \"Ağ ayarlarını onar\"ı kullan.");
        }, after: pending);
    }

    private void SetFailed(string why)
    {
        State = ConnectionState.Failed(why);
        Log.Write($"durum: {State.Title} [{why}]");
        NotifyChanged();
    }

    /// <summary>Önce sistem ayarını geri alır, sonra motoru durdurur.</summary>
    private async Task<bool> TearDownAsync()
    {
        StopTimers();
        var restored = RestoreProxy();
        if (!await Roblox.DisableAsync()) Note = Roblox.Message;
        _engine.Stop();
        Health = null;
        ActiveStrategy = ActiveRobloxStrategy = null;
        Report = null;
        ConnectedSince = null;
        return restored;
    }

    private bool RestoreProxy()
    {
        try { _proxy.Restore(); return true; }
        catch (Exception e) when (IsExpected(e))
        {
            Log.Write($"proxy ayarı geri alınamadı: {e.Message}");
            return false;
        }
    }

    private async Task FailAsync(string why)
    {
        var restored = await TearDownAsync();
        SetFailed(restored ? why : why + " Ağ ayarları da geri alınamadı; Tanılama'daki \"Ağ ayarlarını onar\"ı kullan.");
    }

    /// <summary>Hata ekranındaki halka: ayarlar zaten geri alındı, yalnızca kapalı duruma döner.</summary>
    public void DismissFailure()
    {
        if (State.Kind != StateKind.Failed || _operation is not null) return;
        Report = null;
        Send(EventKind.Stopped);
    }

    /// <summary>Uygulamadan çıkış. false dönerse ayarlar geri alınamamıştır ve çıkış durdurulur.</summary>
    public async Task<bool> ShutdownAsync()
    {
        _quitting = true;
        NetworkChange.NetworkAddressChanged -= OnNetworkAddressChanged;
        _scanCancel?.Cancel();
        if (_scanTask is { } scan) await scan;
        var pending = _operation;
        _operationCancel?.Cancel();
        if (State.IsActive) Send(EventKind.StopRequested);
        if (pending is not null) await pending;
        if (await TearDownAsync())
        {
            State = ConnectionState.Off;
            Log.Write("çıkış");
            return true;
        }
        _quitting = false;
        SetFailed("Çıkış durduruldu: ağ ayarları geri alınamadı. Tanılama'daki \"Ağ ayarlarını onar\"ı kullan.");
        return false;
    }

    /// <summary>Windows oturumu kapanırken: beklemeden yalnızca sistem ayarını geri alır.</summary>
    public void EmergencyRestore()
    {
        _quitting = true;
        RestoreProxy();
    }

    // ---- Doğrulama ----

    private async Task VerifyAsync(int attempts, CancellationToken ct)
    {
        Send(EventKind.VerificationStarted);
        var verifier = new Verifier(_platform.Proxy.VerificationProxy());
        while (true)
        {
            var report = await verifier.FullReportAsync(Settings.DiscordEnabled, Settings.RobloxEnabled, ct);
            Log.Write($"doğrulama: {report.LogLine}");
            var good = (!Settings.DiscordEnabled || report.DiscordHealth == ServiceHealth.Reachable) && (!Settings.RobloxEnabled || report.RobloxPassed);
            if (good || --attempts <= 0)
            {
                Report = report;
                break;
            }
            // Geçici olabilir: proxy değişikliği yayılıyor ya da tek bir el sıkışma yavaş kaldı.
            await Task.Delay(1500, ct);
        }
        ct.ThrowIfCancellationRequested();
        var finished = Report;
        Send(new StateEvent(EventKind.VerificationFinished, finished.Outcome));
        if (State.Kind == StateKind.Failed)
        {
            var why = State.Reason!;
            await FailAsync(why);
            // Hata ekranı ve Tanılama, hangi kontrolün geçmediğini göstermeye devam etsin.
            Report = finished;
        }
        else ConnectedSince ??= DateTime.Now;
    }

    public void TestNow()
    {
        if (_operation is null && State.IsSettled) Run(ct => VerifyAsync(1, ct));
    }

    public void RetryProfiles()
    {
        if (_operation is not null || !State.IsSettled) return;
        Settings.Forget(_network.Key);
        Send(EventKind.VerificationStarted);
        Run(async ct =>
        {
            try
            {
                await _engine.SetStrategyAsync(StrategyInfo.AutoOrder[0]);
                await SelectProfilesAsync(StrategyInfo.AutoOrder[0], ct);
                State = new ConnectionState(StateKind.EngineRunning);
                await VerifyAsync(2, ct);
            }
            catch (Exception e) when (!ct.IsCancellationRequested && IsExpected(e)) { await FailAsync(e.Message); }
        });
    }

    // ---- Hizmetler ----

    public void SetServices(bool discord, bool roblox)
    {
        if (discord == Settings.DiscordEnabled && roblox == Settings.RobloxEnabled) return;
        (Settings.DiscordEnabled, Settings.RobloxEnabled) = (discord, roblox);
        Settings.Save();
        NotifyChanged();
        // Bağlantı açıkken seçim değişirse PAC ve motor kapsamı yeniden kurulur.
        if (_quitting || !State.IsActive || State.Kind == StateKind.Stopping) return;
        Stop();
        _ = RestartAfterStopAsync(_operation);
    }

    private async Task RestartAfterStopAsync(Task? stopping)
    {
        if (stopping is not null) await stopping;
        if (HasService && State.Kind == StateKind.Off) Start();
    }

    /// <summary>Discord'u bu motora yönlendirilmiş olarak açar; açıksa önce kapatır (onay arayüzde alınır).</summary>
    public async Task OpenDiscordAsync()
    {
        if (!Settings.DiscordEnabled || !State.IsSettled || LaunchingDiscord) return;
        LaunchingDiscord = true;
        NotifyChanged();
        try
        {
            if (_platform.Apps.DiscordRunning && !await _platform.Apps.CloseDiscordAsync())
                Note = "Discord kapanmadı. Bildirim alanındaki Discord simgesinden çıkıp yeniden dene.";
            else if (State.IsActive && State.Kind != StateKind.Stopping)
            {
                _platform.Apps.StartDiscord(_engine.Port);
                Log.Write($"Discord Vexa Geçit ile açıldı, port {_engine.Port}");
                Note = "Discord Vexa Geçit ile açıldı. Durdurursan Discord doğrudan bağlantıya döner.";
            }
        }
        catch (Exception e) when (e is Win32Exception or IOException or InvalidOperationException)
        {
            Log.Write($"Discord açılamadı: {e.Message}");
            Note = $"Discord açılamadı: {e.Message}";
        }
        finally
        {
            LaunchingDiscord = false;
            NotifyChanged();
        }
    }

    public void OpenRoblox()
    {
        if (!Settings.RobloxEnabled || !State.IsSettled || _operation is not null) return;
        Run(async ct =>
        {
            await Roblox.StartAsync(ActiveRobloxStrategy ?? Strategy.TlsRecordSni, Provider, _network.HasGlobalIPv6, ct);
            Note = Roblox.Message;
        });
    }

    // ---- Ağımı Tara ----

    public NetworkScanReport? ScanReport { get; internal set; }
    public bool Scanning { get; internal set; }
    public string ScanStep { get; internal set; } = "";
    public double ScanProgress { get; internal set; }
    public Strategy? ScanApplied { get; private set; }
    public bool CanScan => !Scanning && !_quitting && HasService && !State.IsBusy;

    public void StartScan()
    {
        if (!CanScan) return;
        List<ScanService> services = [];
        if (Settings.DiscordEnabled) services.Add(ScanService.Discord);
        if (Settings.RobloxEnabled) services.Add(ScanService.Roblox);
        Scanning = true;
        ScanApplied = null;
        (ScanStep, ScanProgress) = ("Hazırlanıyor", 0);
        _scanCancel = new CancellationTokenSource();
        _scanTask = ScanAsync(services, _scanCancel.Token);
        NotifyChanged();
    }

    private async Task ScanAsync(List<ScanService> services, CancellationToken ct)
    {
        try
        {
            ScanReport = await new NetworkScanner(_executable, Provider).RunAsync(services, (step, fraction) =>
            {
                (ScanStep, ScanProgress) = (step, fraction);
                NotifyChanged();
            }, ct);
            Log.Write($"ağ taraması: {ScanReport.LogLine}");
        }
        catch (OperationCanceledException) { Log.Write("ağ taraması durduruldu"); }
        catch (Exception e)
        {
            Log.Write($"ağ taraması hatası: {e}");
            Note = $"Tarama tamamlanamadı: {e.Message}";
        }
        finally
        {
            Scanning = false;
            NotifyChanged();
        }
    }

    public void CancelScan() => _scanCancel?.Cancel();

    /// <summary>Taramanın önerdiği Discord profili; Roblox profili her Başlat'ta kendiliğinden seçilir.</summary>
    public Strategy? ScanRecommendation => ScanReport?.Of(ScanService.Discord)?.Recommended;

    public Strategy? CurrentProfile => State.IsActive && ActiveStrategy is { } a ? a
        : Settings.AutoProfile ? Settings.LastGood(_network.Key) : Manual;

    public void ApplyScanRecommendation()
    {
        if (ScanReport is not { } report || ScanRecommendation is not { } s) return;
        Settings.Profiles[report.NetworkKey] = s.Id();
        if (!Settings.AutoProfile) Settings.ManualStrategy = s.Id();
        Settings.Save();
        ScanApplied = s;
        NotifyChanged();
        if (!State.IsSettled || !Settings.DiscordEnabled || ActiveStrategy == s || _operation is not null) return;
        Run(async ct =>
        {
            try
            {
                await _engine.SetStrategyAsync(s);
                await _engine.FlushDnsAsync();
                ActiveStrategy = s;
                await VerifyAsync(2, ct);
            }
            catch (Exception e) when (!ct.IsCancellationRequested && IsExpected(e)) { await FailAsync(e.Message); }
        });
    }

    // ---- Güncelleme ----

    public ReleaseInfo? AvailableUpdate { get; internal set; }
    public string? UpdateStatus { get; private set; }
    public bool CheckingUpdate { get; private set; }
    public bool ShowUpdateBanner => AvailableUpdate is { } u && u.Version != Settings.SkippedVersion;

    private async Task UpdateLoopAsync()
    {
        await Task.Delay(TimeSpan.FromSeconds(8));
        while (!_quitting)
        {
            if (Settings.CheckUpdates && UpdateChecker.IsDue(Settings.LastUpdateCheck, DateTime.UtcNow)) await CheckForUpdatesAsync(manual: false);
            await Task.Delay(TimeSpan.FromHours(6));
        }
    }

    public async Task CheckForUpdatesAsync(bool manual)
    {
        if (CheckingUpdate) return;
        CheckingUpdate = true;
        if (manual) UpdateStatus = null;
        NotifyChanged();
        try
        {
            var info = await UpdateChecker.LatestAsync();
            Settings.LastUpdateCheck = DateTime.UtcNow;
            Settings.Save();
            AvailableUpdate = UpdateChecker.IsNewer(info.Version, GecitInfo.AppVersion) ? info : null;
            UpdateStatus = AvailableUpdate is null ? $"Güncelsin ({GecitInfo.AppVersion})." : $"Yeni sürüm var: {info.Version}.";
        }
        catch (Exception e) when (e is UpdateException or HttpRequestException or OperationCanceledException)
        {
            var why = e is UpdateException ? e.Message : Verifier.Describe(e);
            if (manual) UpdateStatus = $"Denetlenemedi: {why}";
            Log.Write($"güncelleme denetlenemedi: {why}");
        }
        finally
        {
            CheckingUpdate = false;
            NotifyChanged();
        }
    }

    public void DismissUpdate()
    {
        Settings.SkippedVersion = AvailableUpdate?.Version;
        Settings.Save();
        NotifyChanged();
    }

    public void OpenUpdatePage() { if (AvailableUpdate is { } u) _platform.OpenUrl(u.Page); }

    // ---- Windows açılınca başlat ----

    public string? LoginError { get; private set; }
    public bool LaunchAtLogin
    {
        get
        {
            try { return _platform.Login.IsEnabled; }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException) { return false; }
        }
    }

    public void SetLaunchAtLogin(bool on)
    {
        LoginError = null;
        try { if (on) _platform.Login.Enable(); else _platform.Login.Disable(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or System.Security.SecurityException)
        {
            LoginError = $"Açılış kaydı değiştirilemedi: {e.Message}";
        }
        NotifyChanged();
    }

    // ---- Onarım ve tanılama ----

    /// <summary>Yalnızca Geçit'in PAC adresini gösteren ayarları geri alır.</summary>
    public void Repair()
    {
        if (_operation is not null || State.IsBusy) return;
        if (State.IsActive) { Stop(); return; }
        try
        {
            var count = _proxy.Restore();
            Note = count == 0 ? "Vexa Geçit'ten kalmış bir ayar bulunamadı; ağ ayarları temiz." : "Vexa Geçit'in proxy ayarı geri alındı.";
            if (State.Kind == StateKind.Failed) State = ConnectionState.Off;
        }
        catch (Exception e) when (IsExpected(e))
        {
            Note = $"Geri alınamadı: {e.Message} Windows Ayarları › Ağ ve İnternet › Proxy'den \"Kurulum betiği kullan\"ı kapat.";
        }
        NotifyChanged();
    }

    public bool Exporting { get; private set; }

    public async Task ExportDiagnosticsAsync()
    {
        if (Exporting) return;
        Exporting = true;
        NotifyChanged();
        try
        {
            var summary = Summary();
            var changeProxy = State.Kind is StateKind.Off or StateKind.Failed && _operation is null && !Scanning;
            var path = await Task.Run(() => DiagnosticsExport.Create(_platform, _proxy, Log, summary, changeProxy));
            Note = $"Tanılama dosyası Masaüstü'ne kaydedildi: {Path.GetFileName(path)}";
            _platform.RevealInFolder(path);
        }
        catch (Exception e) when (IsExpected(e)) { Note = $"Tanılama dosyası kaydedilemedi: {e.Message}"; }
        finally
        {
            Exporting = false;
            NotifyChanged();
        }
    }

    public void OpenLogFolder()
    {
        Directory.CreateDirectory(Log.Folder);
        _platform.RevealInFolder(Log.Folder);
    }

    private string Summary() => string.Join('\n',
        $"durum: {State.Title}{(State.Reason is { } r ? $" ({r})" : "")}",
        $"hizmetler: Discord={Settings.DiscordEnabled} Roblox={Settings.RobloxEnabled}",
        $"profil: otomatik={Settings.AutoProfile} etkin={ActiveStrategy?.Id() ?? "-"} roblox={ActiveRobloxStrategy?.Id() ?? "-"} dns={Settings.Provider}",
        $"son rapor: {Report?.LogLine ?? "-"}",
        $"profil denemeleri: {string.Join(", ", Trials.Select(t => $"{t.Strategy.Id()} {t.PassedCount}/{Checks.Discord.Length}"))}",
        $"roblox uygulaması: {Roblox.StateTitle}; {string.Join(" | ", Roblox.Diagnostics.TakeLast(5).Select(d => d.SafeLogLine))}",
        $"tarama: {ScanReport?.LogLine ?? "-"}",
        $"not: {Note ?? "-"}", "");

    private void RecoverLeftovers()
    {
        try
        {
            if (_proxy.Restore() > 0) Note = "Önceki çalışmadan kalan proxy ayarı temizlendi.";
        }
        catch (Exception e) when (IsExpected(e))
        {
            Log.Write($"kalan ayar temizlenemedi: {e.Message}");
            Note = "Önceki proxy ayarı geri alınamadı; Tanılama'daki \"Ağ ayarlarını onar\"ı kullan.";
        }
    }

    // ---- Gözetim ----

    private void EngineCrashed(int code)
    {
        if (!State.IsActive || State.Kind == StateKind.Stopping) return;
        var pending = _operation;
        _operationCancel?.Cancel();
        Report = null;
        _crashes.RemoveAll(t => DateTime.UtcNow - t > TimeSpan.FromMinutes(1));
        _crashes.Add(DateTime.UtcNow);
        var restart = _crashes.Count <= 2;
        Log.Write($"motor beklenmedik biçimde kapandı (kod {code})");
        Send(new StateEvent(EventKind.EngineExited, Restarting: true));
        Run(async ct =>
        {
            if (!restart) { await FailAsync($"Motor 1 dakika içinde tekrar tekrar kapandı (kod {code}). {_engine.LastErrors}"); return; }
            try
            {
                var s = ActiveStrategy ?? StrategyInfo.AutoOrder[0];
                var roblox = ActiveRobloxStrategy ?? s;
                await _engine.StartAsync(Options(s), ct);
                if (Settings.RobloxEnabled) await _engine.SetRobloxStrategyAsync(roblox);
                Send(EventKind.EngineReady);
                _proxy.Apply(_engine.Port);
                StartTimers();
                await VerifyAsync(3, ct);
            }
            catch (Exception e) when (!ct.IsCancellationRequested && IsExpected(e)) { await FailAsync($"Motor yeniden başlatılamadı: {e.Message}"); }
        }, after: pending);
    }

    private void StartTimers()
    {
        StopTimers();
        _timers = new CancellationTokenSource();
        _ = HealthLoopAsync(_timers.Token);
        _ = WatchLoopAsync(_timers.Token);
    }

    private void StopTimers()
    {
        _timers?.Cancel();
        _timers = null;
    }

    /// <summary>Yalnızca yerel sayaçlar; ağ trafiği üretmez.</summary>
    private async Task HealthLoopAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(3));
        try
        {
            while (await timer.WaitForNextTickAsync(ct))
            {
                var health = await _engine.HealthAsync();
                if (ct.IsCancellationRequested) return;
                Health = health ?? Health;
                if (Settings.RobloxEnabled) await Roblox.RefreshAsync();
                NotifyChanged();
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Log.Write($"sayaç döngüsü durdu: {e}"); }
    }

    /// <summary>Proxy ayarının yerinde durduğunu ve bilgisayarın uykudan uyanıp uyanmadığını denetler.</summary>
    private async Task WatchLoopAsync(CancellationToken ct)
    {
        using var timer = new PeriodicTimer(TimeSpan.FromSeconds(15));
        var last = DateTime.UtcNow;
        try
        {
            while (await timer.WaitForNextTickAsync(ct))
            {
                var now = DateTime.UtcNow;
                var slept = now - last > TimeSpan.FromSeconds(60);
                last = now;
                if (slept) { _ = NetworkMayHaveChangedAsync("uyanma", TimeSpan.FromSeconds(4)); continue; }
                if (_operation is not null || !State.IsSettled || _proxy.IsActive(_engine.Port)) continue;
                // Başka bir programla sonsuza dek çekişmemek için en fazla üç kez yeniden yazılır.
                if (_reapplied >= 3)
                {
                    Note = "Başka bir program (VPN gibi) Windows proxy ayarını değiştiriyor; tarayıcılar yönlendirilmiyor olabilir.";
                    NotifyChanged();
                    continue;
                }
                _reapplied++;
                _proxy.Apply(_engine.Port);
                Log.Write("proxy ayarı değişmişti, yeniden yazıldı");
            }
        }
        catch (OperationCanceledException) { }
        catch (Exception e) { Log.Write($"gözetim döngüsü durdu: {e}"); }
    }

    private void OnNetworkAddressChanged(object? sender, EventArgs e) =>
        _context.Post(_ => _ = NetworkMayHaveChangedAsync("ağ değişimi", TimeSpan.FromSeconds(2)), null);

    private async Task NetworkMayHaveChangedAsync(string reason, TimeSpan delay)
    {
        if (_operation is not null || !State.IsSettled || _reevaluating) return;
        _reevaluating = true;
        try
        {
            await Task.Delay(delay);
            var now = NetworkIdentity.Current();
            var changed = now != _network;
            if (_quitting || _operation is not null || !State.IsSettled || (!changed && reason != "uyanma")) return;
            _network = now;
            Log.Write($"yeniden değerlendirme: {reason}");
            Run(async ct =>
            {
                await _engine.FlushDnsAsync();
                await VerifyAsync(2, ct);
            });
            await _operation!;
            if (changed && Settings.AutoProfile && State.IsSettled && _operation is null
                && Settings.DiscordEnabled && Report?.DiscordHealth != ServiceHealth.Reachable)
            {
                Note = "Ağ değişti; profiller yeniden deneniyor.";
                RetryProfiles();
            }
        }
        finally { _reevaluating = false; }
    }
}
