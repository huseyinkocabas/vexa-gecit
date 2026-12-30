#if DEBUG
using Avalonia;
using Avalonia.Controls;
using Avalonia.Media.Imaging;
using Avalonia.Styling;
using Gecit.App;
using Gecit.Engine;
using Gecit.Platform;

namespace Gecit.Arayuz;

/// <summary>Yalnızca geliştirme: bütün ekranları örnek durumlarla, açık ve koyu temada PNG'ye çizer.</summary>
internal static class Onizleme
{
    public static async Task RenderAsync(Application app, string folder)
    {
        Directory.CreateDirectory(folder);
        foreach (var dark in (bool[])[true, false])
        {
            app.RequestedThemeVariant = dark ? ThemeVariant.Dark : ThemeVariant.Light;
            Palet.Apply(dark);
            foreach (var (name, setup, screen) in Scenes())
            {
                var model = new AppModel(new SimulatedPlatform(folder), "", sideEffects: false);
                setup(model);
                var window = new AnaPencere(model, () => { }) { WindowStartupLocation = WindowStartupLocation.Manual, Position = new PixelPoint(40, 60), ShowInTaskbar = false, ShowActivated = false };
                window.Show();
                screen(window, model);
                await Task.Delay(60);
                // Uzun ekranlar tamamı görünsün diye içeriği kadar uzatılır.
                var scroll = window.GetVisualDescendants<ScrollViewer>().FirstOrDefault();
                if (scroll is not null) { window.Height = Math.Max(560, 48 + scroll.Extent.Height); await Task.Delay(60); }
                using var bitmap = new RenderTargetBitmap(new PixelSize(720, (int)(window.ClientSize.Height * 2)), new Vector(192, 192));
                bitmap.Render(window);
                bitmap.Save(Path.Combine(folder, $"{(dark ? "koyu" : "acik")}-{name}.png"), new PngBitmapEncoderOptions());
                window.Hide();
            }
        }
    }

    /// <summary>
    /// Uygulamayı gerçek motorla ve bellekteki proxy ile baştan sona dener: düğmelere tıklanır, sonuç
    /// beklenir. Hata varsa istisna fırlatır.
    /// </summary>
    public static async Task DriveAsync(AnaPencere window, AppModel model, string folder)
    {
        Directory.CreateDirectory(folder);
        var steps = 0;
        async Task Until(string what, Func<bool> done, int seconds = 20)
        {
            var end = DateTime.UtcNow.AddSeconds(seconds);
            while (!done()) { if (DateTime.UtcNow > end) throw new TimeoutException($"olmadı: {what} (durum {model.State})"); await Task.Delay(50); }
            await Task.Delay(120);
            using var bitmap = new RenderTargetBitmap(new PixelSize(720, 1120), new Vector(192, 192));
            bitmap.Render(window);
            bitmap.Save(Path.Combine(folder, $"{++steps:00}.png"), new PngBitmapEncoderOptions());
            Console.WriteLine($"  {steps:00} {what}");
        }
        Button? Find(string name) => window.GetVisualDescendants<Button>().FirstOrDefault(c => c.IsEffectivelyVisible && c.IsEffectivelyEnabled
            && Avalonia.Automation.AutomationProperties.GetName(c) == name);
        // Gerçek tıklamayla aynı yol: erişilebilirlik arayüzü.
        async Task Click(string name)
        {
            for (var i = 0; i < 60 && Find(name) is null; i++) await Task.Delay(50);
            var peer = Avalonia.Automation.Peers.ControlAutomationPeer.CreatePeerForElement(Find(name) ?? throw new InvalidOperationException($"bulunamadı ya da kapalı: {name}"));
            if (peer.GetProvider<Avalonia.Automation.Provider.IToggleProvider>() is { } t) t.Toggle();
            else peer.GetProvider<Avalonia.Automation.Provider.IInvokeProvider>()!.Invoke();
        }
        var proxy = ((SimulatedPlatform)Program.LastPlatform!).Memory;

        await Until("açılış ekranı", () => model.State.Kind == StateKind.Off);
        await Click("Başlat");
        await Until("bağlanıyor", () => model.Phase == Phase.Connecting);
        await Until("bağlandı", () => model.Phase == Phase.Connected && model.CurrentOperation is null, 40);
        if (!proxy.States[""].PacEnabled) throw new InvalidOperationException("proxy yazılmadı");
        await Click("Discord uygulamasını aç");
        await Until("Discord açıldı notu", () => model.Note?.Contains("Discord Vexa Geçit ile açıldı", StringComparison.Ordinal) == true);
        await Click("Tanılama");
        await Click("Testi yeniden çalıştır");
        await Until("test sürüyor", () => model.State.Kind == StateKind.Verifying);
        await Until("test bitti", () => model.Phase == Phase.Connected && model.CurrentOperation is null);
        await Click("Tanılama dosyasını kaydet");
        await Until("tanılama dosyası", () => !model.Exporting && model.Note?.Contains(".zip", StringComparison.Ordinal) == true);
        await Click("Geri");
        await Click("Ayarlar");
        await Click("Ağımı Tara");
        await Click("Taramayı başlat");
        await Until("tarama sürüyor", () => model.Scanning && model.ScanProgress > 0.2);
        await Until("tarama bitti", () => !model.Scanning && model.ScanReport is not null, 40);
        window.RaiseEvent(new Avalonia.Input.KeyEventArgs { RoutedEvent = Avalonia.Input.InputElement.KeyDownEvent, Key = Avalonia.Input.Key.Escape });
        await Click("Geri");
        await Click("Roblox");
        await Until("hizmet değişince yeniden bağlandı", () => model.Phase == Phase.Connected && !model.Settings.RobloxEnabled && model.Report?.RobloxRequested == false && model.CurrentOperation is null, 40);
        window.Close();
        await Until("ilk kapatmada bilgi", () => window.IsVisible);
        await Click("Tamam");
        await Until("pencere gizlendi, bağlantı sürüyor", () => !window.IsVisible && model.State.IsActive);
        window.Open();
        await Until("pencere geri geldi", () => window.IsVisible);
        await Click("Durdur");
        await Until("durdu", () => model.State.Kind == StateKind.Off && !proxy.States[""].PacEnabled);
        await Click("Başlat");
        await Until("bağlanırken çıkış", () => model.Phase == Phase.Connecting);
    }

    private static IEnumerable<T> GetVisualDescendants<T>(this Visual v) => Avalonia.VisualTree.VisualExtensions.GetVisualDescendants(v).OfType<T>();

    private static VerificationReport Report(params CheckId[] failing) => new(
        [.. Checks.Discord.Concat(Checks.Roblox).Select((id, i) => new CheckResult(id, !failing.Contains(id), failing.Contains(id) ? "zaman aşımı" : "HTTP 200", 80 + 23 * i)), new(CheckId.SystemPath, true, "", 90)], true, true);

    private static IEnumerable<(string, Action<AppModel>, Action<AnaPencere, AppModel>)> Scenes()
    {
        static void Nothing(AnaPencere w, AppModel m) { }
        static void Connected(AppModel m)
        {
            m.State = new(StateKind.Partial);
            m.Report = Report();
            m.ActiveStrategy = Strategy.TlsRecordSni;
            m.ConnectedSince = DateTime.Now.AddMinutes(-83);
            m.Health = new EngineHealth { Active = 4, Total = 128, Failed = 1, Desynced = 97, BytesUp = 1_240_000, BytesDown = 84_300_000, DnsOk = 31 };
        }
        yield return ("01-kapali", _ => { }, Nothing);
        yield return ("02-baglaniyor", m => m.State = new(StateKind.Starting), Nothing);
        yield return ("03-bagli", Connected, Nothing);
        yield return ("04-kismi-not", m => { Connected(m); m.Report = Report(CheckId.Cdn); m.Note = "Başka bir program (VPN gibi) Windows proxy ayarını değiştiriyor; tarayıcılar yönlendirilmiyor olabilir."; }, Nothing);
        yield return ("05-hata", m => { m.State = ConnectionState.Failed("Hiçbir profil Discord'a ulaşamadı. İnternet bağlantını denetle; sorun sürerse Ayarlar › Ağımı Tara engelin türünü gösterir."); m.Report = Report(Checks.Discord); m.AvailableUpdate = new("0.4.0", new Uri("https://example.com")); }, Nothing);
        yield return ("05b-hata-not", m => { m.State = ConnectionState.Failed("Motor 1 dakika içinde tekrar tekrar kapandı (kod 3). Ağ ayarları da geri alınamadı; Tanılama'daki \"Ağ ayarlarını onar\"ı kullan."); m.Note = "Başka bir program (VPN gibi) Windows proxy ayarını değiştiriyor; tarayıcılar yönlendirilmiyor olabilir."; }, Nothing);
        yield return ("06-guncelleme", m => { Connected(m); m.AvailableUpdate = new("0.4.0", new Uri("https://example.com")); }, Nothing);
        yield return ("07-tanilama", m => { Connected(m); m.Report = Report(CheckId.Cdn); }, (w, m) => w.Show(new TanilamaEkrani(m, w)));
        yield return ("08-ayarlar", m => { m.Settings.AutoProfile = false; }, (w, m) => w.Show(new AyarlarEkrani(m, w)));
        yield return ("09-ayarlar-bagli", m => { Connected(m); m.Trials = [new(Strategy.TlsRecordSni, Report()), new(Strategy.DnsOnly, Report(Checks.Discord))]; }, (w, m) => w.Show(new AyarlarEkrani(m, w)));
        yield return ("10-tarama", _ => { }, (w, m) => w.Show(new TaramaEkrani(m, w)));
        yield return ("11-taraniyor", m => { m.Scanning = true; m.ScanProgress = 0.45; m.ScanStep = "Profil deneniyor: TLS kayıt bölme (baş)"; }, (w, m) => w.Show(new TaramaEkrani(m, w)));
        yield return ("12-tarama-sonucu", m => m.ScanReport = Scan(), (w, m) => w.Show(new TaramaEkrani(m, w)));
        yield return ("13-onay", Connected, (w, _) => w.Confirm("Discord yeniden başlatılsın mı?", "Sesli görüşmelerin çalışması için Discord'un Vexa Geçit ile açılması gerekir. Açık olan Discord kapatılıp yeniden açılacak.", "Yeniden başlat", () => { }));
        yield return ("14-onarma", _ => { }, (w, _) => w.Confirm("Ağ ayarları onarılsın mı?", "Vexa Geçit'ten kalmış proxy ayarı geri alınır. Başka ayarlara dokunulmaz.", "Onar", () => { }, destructive: true));
    }

    private static NetworkScanReport Scan()
    {
        static StrategyResult[] Profiles(int total) => [.. StrategyInfo.AutoOrder.Select(s => new StrategyResult(s, s == Strategy.DnsOnly ? 0 : total, total, s == Strategy.DnsOnly ? null : 120))];
        var ok = new ConnectOutcome(ConnectKind.Connected, 14);
        return new NetworkScanReport(DateTime.Now, "ornek", new HealthScan(false, ok, 14, 30, DohProvider.Cloudflare, ok),
        [
            new(ScanService.Discord, ["195.175.254.2"], ["162.159.135.232"], DnsFinding.WrongAddress, DirectFinding.Dpi, "TCP: bağlandı (14 ms) · TLS: bağlantı kesildi") { Profiles = Profiles(4) },
            new(ScanService.Roblox, ["195.175.254.2"], ["128.116.0.1"], DnsFinding.WrongAddress, DirectFinding.Dpi, "") { Profiles = [.. Profiles(5).Select(p => p with { Passed = Math.Min(p.Passed, 4) })] },
        ], null);
    }
}
#endif
