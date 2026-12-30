using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Layout;
using Avalonia.Media;
using Gecit.App;
using static Gecit.Arayuz.Parca;

namespace Gecit.Arayuz;

/// <summary>Tek pencere: içinde ekranlar değişir. Kapatınca bildirim alanına iner.</summary>
internal sealed class AnaPencere : Window
{
    private readonly AppModel _model;
    private readonly Panel _root = new();
    private readonly ContentControl _screen = new();
    private Control? _dialog;
    private Ekran Current => (Ekran)_screen.Content!;

    public AnaPencere(AppModel model, Action quit)
    {
        _model = model;
        Quit = quit;
        Title = "Vexa Geçit";
        (Width, Height, CanResize, CanMaximize) = (360, 560, false, false);
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Background = Palet.Window;
        Icon = new WindowIcon(Avalonia.Platform.AssetLoader.Open(AssetUri("uygulama.ico")));
        _root.Children.Add(_screen);
        Content = _root;
        Home();
        _model.Changed += () => { if (IsVisible) Current.Refresh(); };
    }

    public Action Quit { get; }

    public void Show(Ekran screen)
    {
        _screen.Content = screen;
        // Klavye kullanan biri, silinen düğmede değil yeni ekranda kalsın.
        _screen.Focus();
    }

    public void Home() => Show(new AnaEkran(_model, this));

    public void Open()
    {
        Current.Refresh();
        Show();
        WindowState = WindowState.Normal;
        Activate();
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        if (e.Key == Key.Escape && !e.Handled)
        {
            if (_dialog is not null) CloseDialog();
            else Current.GoBack();
            e.Handled = true;
        }
        base.OnKeyDown(e);
    }

    protected override void OnClosing(WindowClosingEventArgs e)
    {
        base.OnClosing(e);
        if (e.CloseReason is WindowCloseReason.OSShutdown or WindowCloseReason.ApplicationShutdown) return;
        e.Cancel = true;
        if (_model.Settings.TrayHintShown) { Hide(); return; }
        _model.Settings.TrayHintShown = true;
        _model.Settings.Save();
        Ask("Vexa Geçit açık kalıyor", "Pencereyi kapatınca Vexa Geçit, sağ alttaki bildirim alanında çalışmaya devam eder. Çıkmak için oradaki simgeye sağ tıkla.",
            "Tamam", Hide, "Şimdi çık", Quit);
    }

    public void Confirm(string title, string message, string action, Action confirmed, bool destructive = false) =>
        Ask(title, message, action, confirmed, "Vazgeç", null, destructive);

    private void Ask(string title, string message, string action, Action primary, string other, Action? secondary, bool destructive = false)
    {
        CloseDialog();
        var yes = Pill(action, () => { CloseDialog(); primary(); }, prominent: true, stretch: true);
        if (destructive) yes.Background = Palet.Red;
        var no = Pill(other, () => { CloseDialog(); secondary?.Invoke(); }, stretch: true);
        Grid.SetColumn(yes, 1);
        var heading = Text(title, 15, weight: FontWeight.SemiBold, wrap: true);
        var card = new Border
        {
            Background = Palet.Card, BorderBrush = Palet.CardStroke, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(12),
            Margin = new Thickness(24), Padding = new Thickness(18), VerticalAlignment = VerticalAlignment.Center,
            Child = new StackPanel
            {
                Spacing = 10,
                Children = { heading, Text(message, 12.5, Palet.Secondary, wrap: true), new Grid { ColumnDefinitions = new ColumnDefinitions("*,*"), ColumnSpacing = 8, Margin = new Thickness(0, 6, 0, 0), Children = { no, yes } } },
            },
        };
        Avalonia.Automation.AutomationProperties.SetName(card, title);
        _dialog = new Panel { Children = { new Border { Background = Brushes.Black, Opacity = 0.45 }, card } };
        // Arkadaki ekran klavyeyle de kullanılamasın.
        _screen.IsEnabled = false;
        _root.Children.Add(_dialog);
        yes.Focus();
    }

    private void CloseDialog()
    {
        if (_dialog is null) return;
        _root.Children.Remove(_dialog);
        _dialog = null;
        _screen.IsEnabled = true;
    }
}
