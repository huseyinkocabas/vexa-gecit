using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Gecit.App;
using static Gecit.Arayuz.Parca;

namespace Gecit.Arayuz;

/// <summary>"Ağımı Tara": ağın engelini, genel durumunu ve çalışan profili gösterir. Sistem ayarlarına dokunmaz.</summary>
internal sealed class TaramaEkrani : Ekran
{
    private readonly AppModel _m;
    private readonly AnaPencere _window;

    public TaramaEkrani(AppModel model, AnaPencere window)
    {
        (_m, _window) = (model, window);
        Content = Page("Ağımı Tara", () => GoBack(), new StackPanel
        {
            Children =
            {
                Dynamic(() => _m.Scanning ? "tarıyor" : $"{_m.ScanReport?.Date.Ticks}{_m.ScanApplied}{_m.CurrentProfile}{_m.State.IsActive}{_m.CanScan}{_m.Note}",
                    () => _m.Scanning ? Progress() : _m.ScanReport is { } r ? Results(r) : Intro()),
            },
        });
    }

    public override bool GoBack() { _window.Show(new AyarlarEkrani(_m, _window)); return true; }

    private StackPanel Intro()
    {
        var panel = new StackPanel
        {
            Spacing = 14,
            Children =
            {
                Group("NE YAPAR", null, ValueRow("Ağ sağlığı", "İnternet, gecikme, DNS", icon: Simge.Radar), ValueRow("Engel türü", "DNS ve DPI", icon: Simge.Shield),
                    ValueRow("Çalışan profil", "Profiller tek tek", icon: Simge.Sliders)),
                Footnote("Profiller geçici, ayrı bir motorla denenir. Sistem ayarlarına ve açık bağlantına dokunulmaz. Birkaç saniye sürer."),
                ScanButton("Taramayı başlat", true),
            },
        };
        if (_m.Note is { } note) panel.Children.Add(Footnote(note, Simge.Info));
        return panel;
    }

    private Dugme ScanButton(string title, bool prominent)
    {
        var button = Pill(title, _m.StartScan, prominent, icon: Simge.Radar, stretch: true);
        ToolTip.SetShowOnDisabled(button, true);
        button.IsEnabled = _m.CanScan;
        return button.Tip(!_m.HasService ? "En az bir hizmet seç." : _m.CanScan ? "Ağı tarar." : "Bağlantı kurulurken tarama yapılamaz.");
    }

    private StackPanel Progress()
    {
        var bar = new ProgressBar { Minimum = 0, Maximum = 1, Height = 4, MinHeight = 4, Foreground = Palet.Green };
        var step = Text("", 12, Palet.Secondary);
        Live(() => (bar.Value, step.Text) = (_m.ScanProgress, _m.ScanStep));
        return new StackPanel
        {
            Spacing = 12,
            Children = { Group("TARANIYOR", null, new StackPanel { Spacing = 8, Margin = new Thickness(12), Children = { bar, step } }), Pill("Durdur", _m.CancelScan) },
        };
    }

    private StackPanel Results(NetworkScanReport report)
    {
        var panel = new StackPanel
        {
            Spacing = 14,
            Children =
            {
                Group("SONUÇ", null, [.. report.Services.Select(s =>
                {
                    var (icon, color) = s.IsClear ? (Simge.Check, Palet.Green) : s.Recommended is not null ? (Simge.Shield, Palet.Green) : (Simge.Warning, Palet.Amber);
                    var picture = Simge.Draw(icon, 16, color);
                    picture.VerticalAlignment = VerticalAlignment.Top;
                    picture.Margin = new Thickness(0, 0, 10, 0);
                    DockPanel.SetDock(picture, Dock.Left);
                    return (Control)new DockPanel { Margin = new Thickness(12, 9), Children = { picture, Text(s.Summary, 12, wrap: true) } };
                })]),
            },
        };
        if (Recommendation(report) is { } recommendation) panel.Children.Add(recommendation);
        var h = report.Health;
        panel.Children.Add(Group("AĞ SAĞLIĞI", null,
            ValueRow("İnternet", h.Internet.IsConnected ? "Var" : h.Internet.Title, h.Internet.IsConnected),
            ValueRow("Gecikme", h.LatencyMs is { } ms ? $"{ms} ms" : "Ölçülemedi", h.LatencyMs is { } l ? l < 100 : null),
            ValueRow("Sistem DNS yanıtı", h.SystemDnsMs is { } d ? $"{d} ms" : "Yanıt yok", h.SystemDnsMs is not null),
            ValueRow($"Şifreli DNS ({h.Provider})", h.EncryptedDns.Milliseconds is { } e ? $"{e} ms" : h.EncryptedDns.Title, h.EncryptedDns.IsConnected),
            ValueRow("IPv6", h.HasIPv6 ? "Var" : "Yok")));
        foreach (var s in report.Services) panel.Children.Add(Service(s));
        if (report.EngineError is { } error) panel.Children.Add(Footnote($"Profiller denenemedi: {error}", Simge.Warning));
        panel.Children.Add(ScanButton("Yeniden tara", false));
        var date = Text($"Son tarama {report.Date:HH\\:mm}", 11, Palet.Tertiary);
        date.HorizontalAlignment = HorizontalAlignment.Center;
        panel.Children.Add(date);
        return panel;
    }

    private StackPanel? Recommendation(NetworkScanReport report)
    {
        if (_m.ScanRecommendation is not { } s)
            return report.Of(ScanService.Discord) is null && report.Of(ScanService.Roblox)?.Recommended is { } r
                ? Group("ROBLOX PROFİLİ", "Roblox profili her Başlat'ta kendiliğinden seçilir; ayrıca uygulamaya gerek yok.", ValueRow(r.Title(), "Otomatik", true)) : null;
        var (current, applied) = (_m.CurrentProfile, _m.ScanApplied == s);
        var text = "Tüm Discord kontrollerini geçen en az müdahaleli profil.";
        if (current is { } c && c != s && report.Of(ScanService.Discord)!.Profiles.Any(p => p.Strategy == c && p.FullyPassed))
            text += $" Şu anki profilin ({c.Title()}) de çalışıyor; değiştirmek zorunda değilsin.";
        if (applied) text += _m.State.IsActive ? " Bağlantı bu profille yeniden doğrulanır." : " Bu ağda bir sonraki Başlat'ta kullanılır.";
        Control trailing = applied || (current == s && _m.ScanApplied is null)
            ? Text(applied ? "Uygulandı" : "Kullanılıyor", 12, Palet.Green) : Pill("Uygula", _m.ApplyScanRecommendation, prominent: true, compact: true);
        return Group("ÖNERİLEN PROFİL", text, Row(Text(s.Title()), trailing));
    }

    private static StackPanel Service(ServiceScan s)
    {
        static string Addresses(string[] a) => a.Length == 0 ? "yanıt yok" : string.Join(", ", a.Take(2));
        List<Control> rows =
        [
            ValueRow("DNS", s.Dns.Title(), ScanAnalysis.Good(s.Dns), $"Sistem DNS: {Addresses(s.SystemAddresses)}\nŞifreli DNS: {Addresses(s.EncryptedAddresses)}"),
            ValueRow("Doğrudan", s.Direct.Title(), ScanAnalysis.Good(s.Direct), s.DirectDetail),
        ];
        foreach (var p in s.Profiles)
            rows.Add(Row(IconText(p.FullyPassed ? Simge.Check : Simge.Cross, p.Strategy.Title(), iconColor: p.FullyPassed ? Palet.Green : Palet.Red),
                Text($"{p.Passed}/{p.Total}" + (p.Latency is { } ms ? $" · {ms} ms" : ""), 12, p.FullyPassed ? Palet.Green : Palet.Secondary)).Tip(p.Strategy.Detail()));
        if (s.Profiles.Count == 0) rows.Add(ValueRow("Vexa Geçit profilleri", "Denenmedi"));
        return Group(s.Service == ScanService.Discord ? "DISCORD" : "ROBLOX", $"Denenen ad: {s.Service.Host()}. " + (s.Service == ScanService.Discord
            ? "Profil sütunu: geçen kontrol sayısı (web, API, Gateway, CDN) ve ortanca süre."
            : "Profil sütunu: geçen HTTPS kontrolü sayısı. Oyun içi UDP bu taramayla ölçülemez."), [.. rows]);
    }
}
