using Avalonia.Controls;
using Avalonia.Layout;
using Gecit.App;
using static Gecit.Arayuz.Parca;

namespace Gecit.Arayuz;

/// <summary>Ayarlar. Profil ve DNS bağlantı açıkken değiştirilemez.</summary>
internal sealed class AyarlarEkrani : Ekran
{
    private static readonly Strategy[] Strategies = Enum.GetValues<Strategy>();
    private static readonly DohProvider[] Providers = Enum.GetValues<DohProvider>();
    private readonly AppModel _m;
    private readonly AnaPencere _window;

    public AyarlarEkrani(AppModel model, AnaPencere window)
    {
        (_m, _window) = (model, window);
        var s = _m.Settings;
        bool Active() => _m.State.IsActive;

        Content = Page("Ayarlar", () => GoBack(), new StackPanel
        {
            Children =
            {
                Dynamic(() => $"{_m.LaunchAtLogin}{_m.LoginError}", () => Group("BAŞLANGIÇ",
                    _m.LoginError ?? (_m.LaunchAtLogin ? "Vexa Geçit, bilgisayar açıldığında kendiliğinden açılır. Bağlantı için Başlat'a basman gerekir." : "Kapalıyken Vexa Geçit'i kendin açarsın."),
                    SwitchRow("Windows açılınca başlat", Switch("Windows açılınca başlat", _m.LaunchAtLogin, _m.SetLaunchAtLogin)))),

                Dynamic(() => $"{_m.Scanning}{_m.ScanReport?.Date.Ticks}", () => Group("AĞ TARAMASI", ScanFootnote(),
                    LinkRow(IconText(Simge.Radar, _m.Scanning ? "Ağımı Tara (sürüyor)" : "Ağımı Tara"), () => _window.Show(new TaramaEkrani(_m, _window)), "Ağımı Tara"))),

                Dynamic(() => $"{Active()}", () => Active() ? Footnote("Profil ve DNS ayarları bağlantı kapalıyken değiştirilebilir.", Simge.Lock) : null),

                Dynamic(() => $"{s.AutoProfile}{s.ManualStrategy}{Active()}{_m.State.IsBusy}{_m.ActiveStrategy}{s.DiscordEnabled}", Profile),

                Dynamic(() => $"{Active()}", () =>
                {
                    var picker = Picker("Sağlayıcı", [.. Providers.Select(p => p.Title())], Array.IndexOf(Providers, StrategyInfo.ParseProvider(s.Provider) ?? DohProvider.Cloudflare),
                        i => { s.Provider = Providers[i].Id(); s.Save(); });
                    picker.IsEnabled = !Active();
                    return Group("ŞİFRELİ DNS", "Motor üzerinden geçen adlar bu sağlayıcıya sorulur (DNS-over-HTTPS). Sistem DNS ayarın değiştirilmez.", Row(Text("Sağlayıcı"), picker));
                }),

                Dynamic(() => string.Join(',', _m.Trials.Select(t => $"{t.Strategy}{t.PassedCount}")), () => _m.Trials.Count == 0 ? null
                    : Group("PROFİL DENEMELERİ", null, [.. _m.Trials.Select(t => ValueRow(t.Strategy.Title(),
                        $"{t.PassedCount}/{Checks.Discord.Length}" + (t.Report.DiscordLatency is { } ms ? $" · {ms} ms" : ""), t.FullyPassed ? true : null))])),

                Dynamic(() => $"{_m.Health}", () => _m.Health is not { } h ? null : Group("MOTOR (GERÇEK SAYAÇLAR)", null,
                    ValueRow("Açık bağlantı", $"{h.Active}"), ValueRow("Toplam / hatalı", $"{h.Total} / {h.Failed}"), ValueRow("Bölünen el sıkışma", $"{h.Desynced}"),
                    ValueRow("Aktarılan", $"↑ {Gorunum.Bytes(h.BytesUp)}  ↓ {Gorunum.Bytes(h.BytesDown)}"), ValueRow("DNS (başarılı / hatalı)", $"{h.DnsOk} / {h.DnsFail}"))),

                Dynamic(() => $"{s.CheckUpdates}{_m.UpdateStatus}{_m.AvailableUpdate}{_m.CheckingUpdate}", Updates),

                Group("TANILAMA KAYDI", "Her bağlantının hedef adı, süresi ve kapanış nedeni motor.log dosyasına yazılır; ileti içeriği yazılmaz. Bir sonraki Başlat'ta geçerli olur.",
                    SwitchRow("Ayrıntılı motor kaydı", Switch("Ayrıntılı motor kaydı", s.VerboseLog, on => { s.VerboseLog = on; s.Save(); })),
                    Row(Text("Kayıt klasörü"), Pill("Göster", _m.OpenLogFolder, compact: true))),

                Group("UYGULAMA", "Pencereyi kapatmak bağlantıyı kesmez; Vexa Geçit bildirim alanında çalışmaya devam eder. Çıkınca ağ ayarları geri alınır.",
                    Row(Text("Vexa Geçit'ten çık"), Pill("Çık", _window.Quit, compact: true))),
            },
        });
    }

    public override bool GoBack() { _window.Home(); return true; }

    private static Anahtar Switch(string name, bool on, Action<bool> set)
    {
        var toggle = new Anahtar(name, 32, 19) { IsChecked = on };
        toggle.Click += (_, _) => set(toggle.IsChecked == true);
        return toggle;
    }

    private string ScanFootnote() => _m.ScanReport is not { } r ? "Ağının Discord ve Roblox'u nasıl engellediğini ve hangi profilin çalıştığını ölçer."
        : $"Son tarama {r.Date:HH\\:mm} · " + string.Join(" · ", r.Services.Select(x => $"{x.Service}: "
            + (x.IsClear ? "engel yok" : ScanAnalysis.Good(x.Dns) == false || ScanAnalysis.Good(x.Direct) == false ? "engelli" : "belirsiz")));

    private StackPanel Profile()
    {
        var s = _m.Settings;
        var manual = StrategyInfo.Parse(s.ManualStrategy) ?? Strategy.TlsRecordSni;
        var auto = Switch("Profili otomatik seç", s.AutoProfile, on => { s.AutoProfile = on; s.Save(); _m.NotifyChanged(); });
        auto.IsEnabled = !_m.State.IsActive;
        Control? second = null;
        if (!s.AutoProfile)
        {
            var picker = Picker("Profil", [.. Strategies.Select(x => x.Title())], Array.IndexOf(Strategies, manual), i => { s.ManualStrategy = Strategies[i].Id(); s.Save(); _m.NotifyChanged(); });
            picker.IsEnabled = !_m.State.IsActive;
            second = Row(Text("Profil"), picker);
        }
        else if (_m.State.IsActive && s.DiscordEnabled)
        {
            var retry = Pill("Yeniden dene", _m.RetryProfiles, compact: true);
            retry.IsEnabled = _m.State.IsSettled;
            second = Row(Text(_m.ActiveStrategy is { } a ? $"Etkin: {a.Title()}" : "Etkin profil yok", color: Palet.Secondary), retry);
        }
        return Group("PROFİL", s.AutoProfile
            ? "Profiller sırayla ve süre sınırıyla denenir; tüm Discord kontrollerini geçen en az müdahaleli profil seçilir ve bu ağ için hatırlanır."
            : manual.Detail(), SwitchRow("Profili otomatik seç", auto), second);
    }

    private StackPanel Updates()
    {
        var s = _m.Settings;
        var check = Pill("Şimdi denetle", () => _ = _m.CheckForUpdatesAsync(manual: true), compact: true);
        check.IsEnabled = !_m.CheckingUpdate;
        return Group("GÜNCELLEMELER", (_m.UpdateStatus is { } status ? status + " " : "")
            + "Günde bir kez GitHub'a en son sürüm sorulur; hesap ya da cihaz bilgisi gönderilmez. İndirme ve kurulum sende.",
            SwitchRow("Güncellemeleri denetle", Switch("Güncellemeleri denetle", s.CheckUpdates, on => { s.CheckUpdates = on; s.Save(); })),
            Row(Text($"Sürüm {GecitInfo.AppVersion}"), _m.AvailableUpdate is { } u ? Pill($"{u.Version} sürümünü indir", _m.OpenUpdatePage, prominent: true, compact: true) : check));
    }
}
