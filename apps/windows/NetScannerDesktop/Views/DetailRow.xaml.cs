using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace NetScannerDesktop.Views;

/// <summary>One line of the details pane: what it is, and a value that can be selected.</summary>
public sealed partial class DetailRow : UserControl
{
    public static readonly DependencyProperty ValueProperty = DependencyProperty.Register(
        nameof(Value), typeof(string), typeof(DetailRow), new PropertyMetadata(null));

    public DetailRow()
    {
        InitializeComponent();
    }

    public string Label { get; set; } = string.Empty;

    public string? Value
    {
        get => (string?)GetValue(ValueProperty);
        set => SetValue(ValueProperty, value);
    }

    private Visibility HasValue(string? value) =>
        string.IsNullOrEmpty(value) ? Visibility.Collapsed : Visibility.Visible;

    private string Spoken(string label, string? value) => $"{label}: {value}";
}
