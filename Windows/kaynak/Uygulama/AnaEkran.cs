using Avalonia;
using Avalonia.Automation;
using Avalonia.Controls;
using Avalonia.Controls.Shapes;
using Avalonia.Layout;
using Avalonia.Media;
using Gecit.App;
using static Gecit.Arayuz.Parca;

namespace Gecit.Arayuz;

/// <summary>Ana ekran: durum halkası, hizmetler ve alt satır. Kaydırılmaz.</summary>
internal sealed class AnaEkran : Ekran
{
    private readonly AppModel _m;
    private readonly AnaPencere _window;

    public AnaEkran(AppModel model, AnaPencere window)
    {
        (_m, _window) = (model, window);

        var gear = new Dugme
        {
            Content = Simge.Draw(Simge.Gear, 17, Palet.Secondary, 1.8), Width = 30, Height = 30, HorizontalContentAlignment = HorizontalAlignment.Center,
            VerticalContentAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top, Margin = new Thickness(0, 8, 10, 0),
        }.Tip("Ayarlar");
        AutomationProperties.SetName(gear, "Ayarlar");
        gear.Click += (_, _) => _window.Show(new AyarlarEkrani(_m, _window));

        var title = Text("", 23, weight: FontWeight.SemiBold);
        title.HorizontalAlignment = HorizontalAlignment.Center;
        var detail = Text("", 13, Palet.Secondary, wrap: true);
        detail.TextAlignment = TextAlignment.Center;
        detail.MaxLines = 4;
        AutomationProperties.SetLiveSetting(title, AutomationLiveSetting.Polite);
        Live(() =>
        {
            var phase = _m.Phase;
            title.Text = _m.StatusTitle;
            title.Foreground = phase is Phase.Off or Phase.Stopping ? Palet.Primary : phase.Tint();
            detail.Text = _m.StatusDetail;
            detail.Tip(detail.Text.Length > 120 ? detail.Text : null);
        });

        var services = Services();
        var top = new StackPanel { Children = { Ring(), title, detail, FailureButtons(), services } };
        detail.Margin = new Thickness(28, 6, 28, 0);
        // Hata durumunda düğmelere ve nota yer açmak için aralıklar daralır.
        Live(() =>
        {
            var failed = _m.Phase == Phase.Failed;
            top.Margin = new Thickness(0, failed ? 16 : 56, 0, 0);
            title.Margin = new Thickness(20, failed ? 14 : 22, 20, 0);
            services.Margin = new Thickness(20, failed ? 14 : 22, 20, 0);
        });

        var bottom = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Children = { Notice(), Footer() } };
        Content = new Panel { Children = { top, bottom, gear } };
    }

    private Dugme Ring()
    {
        var button = new Dugme { Width = 144, Height = 144, CornerRadius = new CornerRadius(72), HorizontalAlignment = HorizontalAlignment.Center };
        button.Content = Dynamic(() => _m.Phase.ToString(), () => RingFace(_m.Phase));
        button.Click += (_, _) => { if (_m.Phase == Phase.Failed) _m.DismissFailure(); else _m.Toggle(); };
        Live(() =>
        {
            AutomationProperties.SetName(button, _m.Phase.ActionTitle());
            button.IsEnabled = _m.Phase != Phase.Stopping && (_m.Phase != Phase.Off || _m.HasService);
        });
        return button;
    }

    private static Panel RingFace(Phase phase)
    {
        var tint = phase.Tint();
        var idle = phase is Phase.Off or Phase.Stopping;
        var panel = new Panel { Width = 144, Height = 144 };
        panel.Children.Add(new Ellipse { Stroke = phase == Phase.Connecting ? Palet.RingIdle : tint, StrokeThickness = idle || phase == Phase.Connecting ? 3 : 3.5 });
        if (phase == Phase.Connecting) panel.Children.Add(new DonenYay(144, tint, 3.5));
        panel.Children.Add(new Ellipse { Width = 122, Height = 122, Fill = Palet.RingFill });
        if (!idle) panel.Children.Add(new Ellipse { Width = 122, Height = 122, Fill = tint, Opacity = 0.16 });
        var label = Text(phase.ActionTitle(), 13, weight: FontWeight.SemiBold);
        label.HorizontalAlignment = HorizontalAlignment.Center;
        panel.Children.Add(new StackPanel
        {
            Spacing = 7, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center,
            Children = { Simge.Draw(Simge.Power, 34, idle ? Palet.Primary : tint, 2.2), label },
        });
        return panel;
    }

    private StackPanel FailureButtons()
    {
        var retry = Pill("Tekrar dene", _m.Start, prominent: true, icon: Simge.Refresh);
        var row = new StackPanel
        {
            Orientation = Orientation.Horizontal, Spacing = 8, HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 12, 0, 0),
            Children = { retry, Pill("Tanılamayı aç", () => _window.Show(new TanilamaEkrani(_m, _window))) },
        };
        Live(() => { row.IsVisible = _m.Phase == Phase.Failed; retry.IsEnabled = _m.HasService && _m.CurrentOperation is null; });
        return row;
    }

    private Border Services()
    {
        var discord = ServiceRow(Simge.Chat, "Discord", () => _m.DiscordRow, () => _m.Settings.DiscordEnabled, on => _m.SetServices(on, _m.Settings.RobloxEnabled),
            () => _m.DiscordInstalled && !_m.LaunchingDiscord, "Discord'u Vexa Geçit ile aç (sesli görüşme için gerekli)", OpenDiscord);
        var roblox = ServiceRow(Simge.Gamepad, "Roblox", () => _m.RobloxRow, () => _m.Settings.RobloxEnabled, on => _m.SetServices(_m.Settings.DiscordEnabled, on),
            () => _m.RobloxInstalled, "Roblox'u Vexa Geçit ile aç", _m.OpenRoblox);
        var card = Card(new StackPanel { Children = { discord, Divider(58), roblox } }, 12);
        Live(() => card.IsEnabled = _m.Phase != Phase.Stopping);
        return card;
    }

    private DockPanel ServiceRow(string icon, string title, Func<RowStatus> status, Func<bool> isOn, Action<bool> set, Func<bool> canOpen, string openHelp, Action open)
    {
        var tile = new Border { Width = 30, Height = 30, CornerRadius = new CornerRadius(8), Background = Palet.IconTile, Child = Simge.Draw(icon, 16, Palet.Secondary), Margin = new Thickness(0, 0, 12, 0) };
        var toggle = new Anahtar(title);
        toggle.Click += (_, _) => set(toggle.IsChecked == true);
        var openButton = Pill("Aç", open, compact: true).Tip(openHelp);
        AutomationProperties.SetName(openButton, $"{title} uygulamasını aç");
        openButton.Margin = new Thickness(8, 0, 12, 0);
        var line = Text("", 11.5);
        var names = new StackPanel { Spacing = 1, VerticalAlignment = VerticalAlignment.Center, Background = Brushes.Transparent, Children = { Text(title, 14, weight: FontWeight.SemiBold), line } };
        Live(() =>
        {
            var s = status();
            (line.Text, line.Foreground) = (s.Text, s.Color);
            names.Tip(s.Help);
            toggle.IsChecked = isOn();
            openButton.IsVisible = _m.Phase is Phase.Connected or Phase.Partial && isOn() && canOpen();
        });
        DockPanel.SetDock(tile, Dock.Left);
        DockPanel.SetDock(toggle, Dock.Right);
        DockPanel.SetDock(openButton, Dock.Right);
        return new DockPanel { Height = 58, Margin = new Thickness(14, 0), Children = { tile, toggle, openButton, names } };
    }

    private void OpenDiscord()
    {
        if (!_m.DiscordRunning) { _ = _m.OpenDiscordAsync(); return; }
        _window.Confirm("Discord yeniden başlatılsın mı?",
            "Sesli görüşmelerin çalışması için Discord'un Vexa Geçit ile açılması gerekir. Açık olan Discord kapatılıp yeniden açılacak.",
            "Yeniden başlat", () => _ = _m.OpenDiscordAsync());
    }

    /// <summary>Not ile yeni sürüm şeridi aynı yeri kullanır; geçici bilgi olan not önceliklidir.</summary>
    private Control Notice() => Dynamic(() => $"{_m.Note}|{_m.ShowUpdateBanner}|{_m.AvailableUpdate?.Version}|{_m.Phase == Phase.Failed}", () =>
    {
        if (_m.Note is { } note)
        {
            var text = (DockPanel)Footnote(note, Simge.Info);
            ((TextBlock)text.Children[1]).MaxLines = 2;
            ((TextBlock)text.Children[1]).TextTrimming = TextTrimming.CharacterEllipsis;
            text.Margin = new Thickness(22, 0, 22, 12);
            return text.Tip(note);
        }
        if (!_m.ShowUpdateBanner || _m.Phase == Phase.Failed) return null;
        var close = new Dugme { Content = Simge.Draw(Simge.Cross, 12, Palet.Secondary, 2.5), Width = 24, Height = 24, HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center }.Tip("Bu sürüm için gösterme");
        AutomationProperties.SetName(close, "Bu sürüm için gösterme");
        close.Click += (_, _) => _m.DismissUpdate();
        var get = Pill("İndir", _m.OpenUpdatePage, prominent: true, compact: true).Tip("GitHub'daki sürüm sayfasını açar. Vexa Geçit'ten çık ve yeni dosyayı eskisinin üzerine kopyala.");
        var icon = Simge.Draw(Simge.Download, 18, Palet.Accent);
        var names = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0), Children = { Text($"Yeni sürüm: {_m.AvailableUpdate!.Version}", 12, weight: FontWeight.SemiBold), Text("İndirme ve kurulum sende.", 10.5, Palet.Secondary) } };
        DockPanel.SetDock(icon, Dock.Left);
        DockPanel.SetDock(close, Dock.Right);
        DockPanel.SetDock(get, Dock.Right);
        var banner = Card(new DockPanel { Height = 44, Margin = new Thickness(12, 0, 6, 0), Children = { icon, close, get, names } });
        banner.Margin = new Thickness(20, 0, 20, 12);
        return banner;
    });

    private Grid Footer()
    {
        var diagnostics = new Dugme
        {
            Content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 3, Children = { Text("Tanılama", 12, Palet.Secondary), Simge.Draw(Simge.Right, 10, Palet.Secondary, 2.5) } },
            Padding = new Thickness(4), HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Center,
        };
        AutomationProperties.SetName(diagnostics, "Tanılama");
        diagnostics.Click += (_, _) => _window.Show(new TanilamaEkrani(_m, _window));
        var logo = new Image { Height = 24, Opacity = 0.75 };
        void Pick() => logo.Source = Asset(Palet.IsDark ? "vexa-logo-beyaz.png" : "vexa-logo-siyah.png");
        Pick();
        logo.AttachedToVisualTree += (_, _) => { Pick(); Palet.Changed += Pick; };
        logo.DetachedFromVisualTree += (_, _) => Palet.Changed -= Pick;
        RenderOptions.SetBitmapInterpolationMode(logo, Avalonia.Media.Imaging.BitmapInterpolationMode.HighQuality);
        var version = Text($"v{GecitInfo.AppVersion}", 12, Palet.Tertiary);
        version.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(logo, 1);
        Grid.SetColumn(version, 2);
        return new Grid { ColumnDefinitions = new ColumnDefinitions("*,Auto,*"), Margin = new Thickness(18, 0, 22, 14), Children = { diagnostics, logo, version } };
    }
}
