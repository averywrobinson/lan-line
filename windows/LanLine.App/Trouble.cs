using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using LanLine.Core;

namespace LanLine.App;

/// <summary>
/// The connection-trouble alert (beta.14): one plain sentence under the title when a paired computer has been out of reach
/// for 30 s and the facts point at a cause (ConnectionDoctor, shared with the Mac and iPhone). × hides it until the problem
/// or the network changes. The only Windows-only fact is whether this network is set to Public (read, never changed).
/// </summary>
sealed partial class MainWindow
{
    readonly ConnectionWatch _watch = new();
    readonly HashSet<string> _dismissedTrouble = [];
    ConnectionDoctor.Diagnosis? _trouble;
    readonly TextBlock _troubleText = new() { FontSize = 12, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center };
    readonly Button _troubleAction = new() { Content = "Open network settings", FontSize = 11.5, HorizontalAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 4, 0, 0) };
    Border? _troubleBanner;

    Border BuildTroubleBanner()
    {
        var icon = new TextBlock { Text = "", FontFamily = (FontFamily)Application.Current.Resources["IconFont"], FontSize = 13,
                                   Foreground = new SolidColorBrush(Color.FromRgb(0xE8, 0x8A, 0x1A)), Margin = new Thickness(0, 1, 9, 0), VerticalAlignment = VerticalAlignment.Top };
        _troubleText.SetResourceReference(TextBlock.ForegroundProperty, "Text");
        _troubleAction.SetResourceReference(StyleProperty, "LinkButton");
        _troubleAction.Click += (_, _) => OpenNetworkSettings();
        var x = new Button { Content = Glyph_Close, FontFamily = (FontFamily)Application.Current.Resources["IconFont"], FontSize = 8, Margin = new Thickness(8, 2, 0, 0),
                             ToolTip = "Hide this until something changes", VerticalAlignment = VerticalAlignment.Top };
        x.SetResourceReference(StyleProperty, "LinkButton");
        Automation(x, "Dismiss");
        x.Click += (_, _) => { if (_trouble != null) _dismissedTrouble.Add(_trouble.Key); ShowTrouble(null); };
        var words = new StackPanel();
        words.Children.Add(_troubleText);
        words.Children.Add(_troubleAction);
        var row = new DockPanel();
        DockPanel.SetDock(icon, Dock.Left);
        DockPanel.SetDock(x, Dock.Right);
        row.Children.Add(icon); row.Children.Add(x); row.Children.Add(words);
        var b = new Border { Child = row, CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Padding = new Thickness(12, 8, 10, 8),
                             Margin = new Thickness(10, 6, 10, 2), Visibility = Visibility.Collapsed };
        b.SetResourceReference(Border.BackgroundProperty, "InputFill");
        b.SetResourceReference(Border.BorderBrushProperty, "InputStroke");
        _troubleBanner = b;
        return b;
    }

    void CheckTrouble()
    {
        if (_hub == null) return;
        var now = DateTime.UtcNow;
        var up = _partners.Where(p => p.Up).Select(p => p.Id).ToHashSet();
        var f = new ConnectionDoctor.Facts("PC", ConnectionDoctor.Interfaces(), _watch.Partners(_device.Peers, up, now)) { PublicNetwork = OnPublicNetwork() };
        ShowTrouble(_pairing ? null : ConnectionDoctor.Diagnose(f));
    }

    void ShowTrouble(ConnectionDoctor.Diagnosis? d)
    {
        if (d != null && _dismissedTrouble.Contains(d.Key)) d = null;
        if (d == _trouble) return;
        _trouble = d;
        if (d != null) DebugLog($"trouble: {d.Problem}: {d.Message}");
        if (_troubleBanner == null) return;
        _troubleBanner.Visibility = d == null ? Visibility.Collapsed : Visibility.Visible;
        _troubleText.Text = d?.Message ?? "";
        _troubleAction.Visibility = d?.Action == ConnectionDoctor.Action.OpenNetworkSettings ? Visibility.Visible : Visibility.Collapsed;
        Automation(_troubleBanner, d == null ? "" : $"Connection problem: {d.Message}");
    }

    static void OpenNetworkSettings()
    {
        try { Process.Start(new ProcessStartInfo("ms-settings:network-status") { UseShellExecute = true }); } catch (Exception) { }
    }

    /// <summary>Any connected network set to Public (Windows' Network List Manager, read-only). Unknown counts as no.</summary>
    static bool OnPublicNetwork()
    {
        try
        {
            var t = Type.GetTypeFromCLSID(new Guid("DCB00C01-570F-4A9B-8D69-199FDBA5723B"));
            if (t == null) return false;
            dynamic nlm = Activator.CreateInstance(t)!;
            foreach (dynamic n in nlm.GetNetworks(1))   // NLM_ENUM_NETWORK_CONNECTED
                if ((int)n.GetCategory() == 0) return true;   // NLM_NETWORK_CATEGORY_PUBLIC
        }
        catch (Exception) { }
        return false;
    }
}
