using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using LanLine.Core;

namespace LanLine.App;

/// <summary>
/// Long texts as a compact card (beta.14, same rule as the Mac and iPhone): in the feed, the size and the first lines with
/// Show all (expands in place) and Save; above the message box, a "Pasted text" chip instead of a wall of text.
/// </summary>
static class LongText
{
    static FontFamily Mono => new("Cascadia Mono, Consolas");
    /// <summary>Drawing megabytes of text in one box is slow; past this much, Copy and Save have the rest.</summary>
    const int ShownLimit = 200_000;

    static string Shown(string t) => t.Length > ShownLimit ? t[..ShownLimit] + "\n\n… (the rest is in Copy and Save)" : t;

    /// <summary>The text part of a long-text bubble, plus extra context-menu entries.</summary>
    public static FrameworkElement Card(string text, bool incoming, out List<(string, Action)> menu)
    {
        var s = PastedText.Summarize(text);
        var name = incoming ? "Received text.txt" : "Sent text.txt";
        var stack = new StackPanel { MaxWidth = 520 };
        var head = new TextBlock { Text = $"Text · {s.Label}", FontSize = 11, Margin = new Thickness(0, 0, 0, 5) };
        head.SetResourceReference(TextBlock.ForegroundProperty, "Text2");
        stack.Children.Add(head);

        var preview = new TextBlock { Text = s.Preview, FontSize = s.LooksLikeCode ? 12 : 13, TextWrapping = TextWrapping.Wrap,
                                      MaxHeight = (s.LooksLikeCode ? 16 : 18) * PastedText.PreviewLines, TextTrimming = TextTrimming.CharacterEllipsis };
        if (s.LooksLikeCode) preview.FontFamily = Mono;
        preview.SetResourceReference(TextBlock.ForegroundProperty, "Text");
        if (s.Lines > PastedText.PreviewLines)   // fade the last lines: there is more
            preview.OpacityMask = new LinearGradientBrush(new GradientStopCollection
                { new(Colors.Black, 0), new(Colors.Black, 0.55), new(Color.FromArgb(40, 0, 0, 0), 1) }, 90);
        stack.Children.Add(preview);

        TextBox? full = null;
        var links = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(0, 6, 0, 0) };
        var toggle = LinkButton("Show all");
        void Toggle()
        {
            if (full == null)
            {
                full = new TextBox { Text = Shown(text), IsReadOnly = true, TextWrapping = TextWrapping.Wrap, MaxHeight = 360,
                                     VerticalScrollBarVisibility = ScrollBarVisibility.Auto, FontSize = s.LooksLikeCode ? 12 : 13 };
                if (s.LooksLikeCode) full.FontFamily = Mono;
                full.SetResourceReference(FrameworkElement.StyleProperty, "ReadOnlyText");
                MainWindow.Automation(full, "Whole text");
                stack.Children.Insert(stack.Children.IndexOf(preview) + 1, full);
            }
            var open = full.Visibility != Visibility.Visible || preview.Visibility == Visibility.Visible;
            full.Visibility = open ? Visibility.Visible : Visibility.Collapsed;
            preview.Visibility = open ? Visibility.Collapsed : Visibility.Visible;
            toggle.Content = open ? "Show less" : "Show all";
        }
        toggle.Click += (_, _) => Toggle();
        var save = LinkButton("Save…");
        save.Margin = new Thickness(14, 0, 0, 0);
        save.Click += (_, _) => Save(text, name);
        links.Children.Add(toggle);
        links.Children.Add(save);
        stack.Children.Add(links);
        MainWindow.Automation(stack, $"{(incoming ? "Received" : "Sent")} text, {s.Label}");
        menu = [("Show all", Toggle), ("Save…", () => Save(text, name))];
        return stack;
    }

    /// <summary>The chip above the message box for a pasted long text: click to read it, × to take it out.</summary>
    public static Border Chip(string text, Action remove)
    {
        var s = PastedText.Summarize(text);
        var icon = new TextBlock { Text = MainWindow.Glyph_Doc, FontFamily = (FontFamily)Application.Current.Resources["IconFont"], FontSize = 13,
                                   VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 7, 0) };
        icon.SetResourceReference(TextBlock.ForegroundProperty, "Text2");
        var title = new TextBlock { Text = "Pasted text", FontSize = 12, FontWeight = FontWeights.Medium };
        title.SetResourceReference(TextBlock.ForegroundProperty, "Text");
        var size = new TextBlock { Text = s.Label, FontSize = 10.5 };
        size.SetResourceReference(TextBlock.ForegroundProperty, "Text2");
        var names = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        names.Children.Add(title); names.Children.Add(size);
        var x = new Button { Content = MainWindow.Glyph_Close, FontFamily = (FontFamily)Application.Current.Resources["IconFont"], FontSize = 8,
                             Margin = new Thickness(8, 0, 0, 0), ToolTip = "Don't send this", VerticalAlignment = VerticalAlignment.Center };
        x.SetResourceReference(FrameworkElement.StyleProperty, "LinkButton");
        MainWindow.Automation(x, "Remove pasted text");
        x.Click += (_, _) => remove();
        var row = new StackPanel { Orientation = Orientation.Horizontal };
        row.Children.Add(icon); row.Children.Add(names); row.Children.Add(x);
        var chip = new Border { CornerRadius = new CornerRadius(10), BorderThickness = new Thickness(1), Padding = new Thickness(10, 4, 8, 4),
                                Margin = new Thickness(0, 0, 6, 6), Child = row, ToolTip = Tip(s.Preview) };
        chip.SetResourceReference(Border.BackgroundProperty, "InputFill");
        chip.SetResourceReference(Border.BorderBrushProperty, "InputStroke");
        MainWindow.Automation(chip, $"Pasted text, {s.Label}");
        return chip;
    }

    static ToolTip Tip(string preview) => new() { Content = new TextBlock { Text = preview, MaxWidth = 420, TextWrapping = TextWrapping.Wrap } };

    static Button LinkButton(string label)
    {
        var b = new Button { Content = label, FontSize = 11.5 };
        b.SetResourceReference(FrameworkElement.StyleProperty, "LinkButton");
        return b;
    }

    /// <summary>Save as a .txt file; a failure says why (never a silent no-op).</summary>
    public static void Save(string text, string name)
    {
        var dlg = new Microsoft.Win32.SaveFileDialog { FileName = name, DefaultExt = ".txt", Filter = "Text file (*.txt)|*.txt|All files (*.*)|*.*" };
        if (dlg.ShowDialog() != true) return;
        try { File.WriteAllText(dlg.FileName, text); }
        catch (Exception e) { MessageBox.Show($"Couldn't save {Path.GetFileName(dlg.FileName)}: {e.Message}", "Lan-Line", MessageBoxButton.OK, MessageBoxImage.Warning); }
    }
}
