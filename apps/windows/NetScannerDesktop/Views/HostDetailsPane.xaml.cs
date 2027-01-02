using System;
using System.Collections.Generic;
using System.ComponentModel;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Models;
using NetScannerDesktop.ViewModels;

namespace NetScannerDesktop.Views;

/// <summary>
/// Everything known about the selected device, with values that the table
/// cuts off. It follows the device, so names and ports appear as they arrive.
/// Without a selected device, a summary of the network.
/// </summary>
public sealed partial class HostDetailsPane : UserControl
{
    public static readonly DependencyProperty HostProperty = DependencyProperty.Register(
        nameof(Host), typeof(HostResult), typeof(HostDetailsPane), new PropertyMetadata(null, OnHostChanged));

    public static readonly DependencyProperty SummaryProperty = DependencyProperty.Register(
        nameof(Summary), typeof(NetworkSummary), typeof(HostDetailsPane),
        new PropertyMetadata(null, (pane, _) => ((HostDetailsPane)pane).ShowWhatIsSelected()));

    public HostDetailsPane()
    {
        InitializeComponent();
    }

    public HostResult? Host
    {
        get => (HostResult?)GetValue(HostProperty);
        set => SetValue(HostProperty, value);
    }

    public NetworkSummary? Summary
    {
        get => (NetworkSummary?)GetValue(SummaryProperty);
        set => SetValue(SummaryProperty, value);
    }

    private int selectedCount;

    /// <summary>With several devices selected there is no <see cref="Host"/>, and the pane only says how many.</summary>
    public void ShowSelection(IReadOnlyList<HostResult> hosts)
    {
        selectedCount = hosts.Count;
        SeveralDevicesTitle.Text = $"{hosts.Count:N0} devices selected";
        Host = hosts.Count == 1 ? hosts[0] : null;
        ShowWhatIsSelected();
    }

    public event Action<HostResult>? OpenPortScanRequested;

    private DevicePortScanViewModel? portScan;

    /// <summary>The port scans of this page. Set once, by the page.</summary>
    public DevicePortScanViewModel? PortScan
    {
        get => portScan;
        set
        {
            portScan = value;
            value!.Changed += ShowPortScan;
            Bindings.Update();
            ShowPortScan();
        }
    }

    /// <summary>Shows the scan if it is of this device, and otherwise what is known of its ports.</summary>
    private void ShowPortScan()
    {
        bool isShown = PortScan?.IsFor(Host) == true;
        bool isRunning = PortScan?.IsScanningFor(Host) == true;
        LivePorts.Visibility = isShown ? Visibility.Visible : Visibility.Collapsed;
        SavedPorts.Visibility = isShown ? Visibility.Collapsed : Visibility.Visible;
        ScanProgress.Visibility = isRunning ? Visibility.Visible : Visibility.Collapsed;
        ScanButton.Content = isRunning ? "Stop" : isShown || Host?.HasScannedPorts == true ? "Scan again" : "Scan ports";
        ToolTipService.SetToolTip(ScanButton, isRunning ? "Stop the port scan (Esc)" : null);
    }

    private void OnHostPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(HostResult.HasScannedPorts))
        {
            ShowPortScan();
        }
    }

    /// <summary>Moves the keyboard to the details, once they are there: the pane may just be opening.</summary>
    public void FocusDetails() => DispatcherQueue.TryEnqueue(
        Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => Scroller.Focus(FocusState.Keyboard));

    /// <summary>
    /// The list of ports only makes the rows that show. While the pane
    /// slides in those are few, and it does not hear when more do.
    /// </summary>
    public void RefreshPorts()
    {
        Ports.InvalidateMeasure();
        FoundPorts.InvalidateMeasure();
    }

    /// <summary>The device, or how many there are, or else the summary if there is a subnet to summarize.</summary>
    private void ShowWhatIsSelected()
    {
        bool isNothing = Host is null && selectedCount == 0;
        Scroller.Visibility = Host is null ? Visibility.Collapsed : Visibility.Visible;
        SeveralDevices.Visibility = selectedCount > 1 ? Visibility.Visible : Visibility.Collapsed;
        SummaryScroller.Visibility = isNothing && Summary is not null ? Visibility.Visible : Visibility.Collapsed;
        NoDevice.Visibility = isNothing && Summary is null ? Visibility.Visible : Visibility.Collapsed;
    }

    // Not bound: a binding does not run for a device that is null.
    private static void OnHostChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        var pane = (HostDetailsPane)d;
        pane.ShowWhatIsSelected();
        pane.Scroller.ChangeView(null, 0, null, disableAnimation: true);
        if (e.OldValue is HostResult before)
        {
            before.PropertyChanged -= pane.OnHostPropertyChanged;
        }

        if (e.NewValue is HostResult host)
        {
            host.PropertyChanged += pane.OnHostPropertyChanged;
        }

        pane.ShowPortScan();
    }

    private void ScanButton_Click(object sender, RoutedEventArgs e)
    {
        if (PortScan?.IsScanningFor(Host) == true)
        {
            PortScan.CancelCommand.Execute(null);
        }
        else if (Host is { } host)
        {
            _ = PortScan?.ScanAsync(host);
        }
    }

    private void OpenPortScan_Click(object sender, RoutedEventArgs e)
    {
        if (Host is { } host)
        {
            OpenPortScanRequested?.Invoke(host);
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
}
