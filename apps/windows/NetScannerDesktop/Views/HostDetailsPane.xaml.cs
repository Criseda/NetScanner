using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Models;

namespace NetScannerDesktop.Views;

/// <summary>
/// Everything known about the selected device, with values that the table
/// cuts off. It follows the device, so names and ports appear as they arrive.
/// </summary>
public sealed partial class HostDetailsPane : UserControl
{
    public static readonly DependencyProperty HostProperty = DependencyProperty.Register(
        nameof(Host), typeof(HostResult), typeof(HostDetailsPane), new PropertyMetadata(null, OnHostChanged));

    public HostDetailsPane()
    {
        InitializeComponent();
    }

    public HostResult? Host
    {
        get => (HostResult?)GetValue(HostProperty);
        set => SetValue(HostProperty, value);
    }

    public event Action<HostResult>? ScanPortsRequested;

    /// <summary>Moves the keyboard to the details, once they are there: the pane may just be opening.</summary>
    public void FocusDetails() => DispatcherQueue.TryEnqueue(
        Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => Scroller.Focus(FocusState.Keyboard));

    /// <summary>
    /// The list of ports only makes the rows that show. While the pane
    /// slides in those are few, and it does not hear when more do.
    /// </summary>
    public void RefreshPorts() => Ports.InvalidateMeasure();

    // Not bound: a binding does not run for a device that is null.
    private static void OnHostChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var pane = (HostDetailsPane)d;
        pane.NoDevice.Visibility = e.NewValue is null ? Visibility.Visible : Visibility.Collapsed;
        pane.Scroller.Visibility = e.NewValue is null ? Visibility.Collapsed : Visibility.Visible;
        pane.Scroller.ChangeView(null, 0, null, disableAnimation: true);
    }

    private void ScanPorts_Click(object sender, RoutedEventArgs e)
    {
        if (Host is { } host)
        {
            ScanPortsRequested?.Invoke(host);
        }
    }

    private void OpenPort_Click(object sender, RoutedEventArgs e)
    {
        if (Host is { } host && (sender as FrameworkElement)?.Tag is PortResult port)
        {
            PageHelpers.OpenInBrowser(port.WebAddress(host.IpAddress));
        }
    }

    private string Title(string title) => $"Details of {title}";

    private string ScanText(bool hasScannedPorts) => hasScannedPorts ? "Scan again" : "Scan ports";
}
