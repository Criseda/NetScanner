using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace NetScannerDesktop.Views;

/// <summary>A large figure under a small label, as on Task Manager's Performance page.</summary>
public sealed partial class SummaryFigure : UserControl
{
    public static readonly DependencyProperty ValueProperty = DependencyProperty.Register(
        nameof(Value), typeof(string), typeof(SummaryFigure),
        new PropertyMetadata(null, (figure, _) => ((SummaryFigure)figure).ShowIfKnown()));

    public SummaryFigure()
    {
        InitializeComponent();
        ShowIfKnown();
    }

    public string Label { get; set; } = string.Empty;

    public string? Value
    {
        get => (string?)GetValue(ValueProperty);
        set => SetValue(ValueProperty, value);
    }

    /// <summary>All of it goes while the value is unknown, so that it leaves no gap between the others.</summary>
    private void ShowIfKnown() => Visibility = string.IsNullOrEmpty(Value) ? Visibility.Collapsed : Visibility.Visible;

    private string Spoken(string label, string? value) => $"{label}: {value}";
}
