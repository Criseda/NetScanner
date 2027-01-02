using System;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Navigation;
using NetScannerDesktop.Models;
using NetScannerDesktop.ViewModels;

namespace NetScannerDesktop.Views;

/// <summary>
/// The host that Discovery asks the Port scan page to show.
/// </summary>
/// <param name="MacAddress">As the scan found it, to not show another device's result; null when unknown.</param>
public sealed record PortScanRequest(string IpAddress, string? MacAddress);

/// <summary>
/// Port scan page. The XAML binds to <see cref="ViewModel"/>; this file
/// handles the host box, context actions, and layout sizing.
/// </summary>
public sealed partial class PortScanPage : Page, IResponsivePage
{
    /// <summary>Below this width the port table scrolls sideways instead of squeezing its columns.</summary>
    private const double PortsTableMinWidth = 800;

    public PortScanViewModel ViewModel { get; } = new();

    private bool wideLayout = true;

    public PortScanPage()
    {
        InitializeComponent();
        Loaded += (_, _) => ApplyLayoutMode();
        PageHelpers.FitTableToViewport(PortsTableScroller, PortsTable, PortsTableMinWidth);
        PageHelpers.HideWhenShort(PortsTableScroller, EmptyStateIcon);
        PageHelpers.PlaceSearchBox(ScanForm, FilterBox, besideMinWidth: 960);
        ViewModel.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message, "Slow scan");
        ViewModel.SaveFileAsync = PageHelpers.SaveFileAsync;
        PageHelpers.FilterWhileTyping(IpBox, ViewModel.UpdateSuggestions);
        PageHelpers.KeepText(IpBox, accepted: ViewModel.LoadSuggestion);
        ViewModel.Announce = message => Announcer.Say(StatusLine, message);

        // Page is cached; keep the badge live while a scan runs in the background.
        ViewModel.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(PortScanViewModel.PortCount))
            {
                UpdateBadge();
            }
        };

        foreach (PortRangePreset preset in PortScanViewModel.Presets)
        {
            PresetsMenu.Items.Add(new MenuFlyoutItem
            {
                Text = preset.Display,
                Command = ViewModel.ApplyPresetCommand,
                CommandParameter = preset.Range,
            });
        }
    }

    protected override async void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);

        if (e.Parameter is PortScanRequest host)
        {
            ViewModel.LoadTargetIp(host.IpAddress, host.MacAddress);
        }

        await ViewModel.LoadAsync();
        UpdateBadge();
    }

    private void UpdateBadge() => PageHelpers.Shell?.SetPortBadge(ViewModel.PortCount);

    /// <summary>One button for both, so that the keyboard stays on it when a scan starts or ends.</summary>
    private void ScanButton_Click(object sender, RoutedEventArgs e)
    {
        if (!ViewModel.IsScanButtonReady)
        {
            return;
        }

        if (ViewModel.IsScanning)
        {
            ViewModel.CancelCommand.Execute(null);
        }
        else if (ViewModel.ScanCommand.CanExecute(null))
        {
            ViewModel.ScanCommand.Execute(null);
        }
    }

    // Host box -----------------------------------------------------------------

    private void IpBox_QuerySubmitted(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        // Not already when the arrow keys pass it: Esc could not undo that.
        if (args.ChosenSuggestion is HostSuggestion host)
        {
            ViewModel.LoadSuggestion(host.IpAddress);
        }
        else
        {
            StartScan();
        }
    }

    private void Input_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter)
        {
            StartScan();
            e.Handled = true;
        }
    }

    private void StartScan()
    {
        if (ViewModel.ScanCommand.CanExecute(null))
        {
            ViewModel.ScanCommand.Execute(null);
        }
    }

    // Port actions -------------------------------------------------------------

    private string Host => ViewModel.ResultHost;

    private static int? PortFromTag(object sender) => (sender as FrameworkElement)?.Tag as int?;

    private PortResult? PortResultFromTag(object sender) =>
        PortFromTag(sender) is int port ? ViewModel.OpenPorts.FirstOrDefault(p => p.Port == port) : null;

    private void PortsList_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (PageHelpers.DoubleTappedRow<PortResult>(e) is { } port)
        {
            OpenIfWeb(port);
        }
    }

    private void Rows_ContextRequested(UIElement sender, ContextRequestedEventArgs e) =>
        PageHelpers.OpenRowMenu(e);

    // Preview: a row keeps Enter to itself.
    private void PortsList_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (PageHelpers.IsCopyShortcut(e) && PageHelpers.RowFor<PortResult>(e, PortsList) is { } port)
        {
            CopyText($"{Host}:{port.Port}");
            e.Handled = true;
        }
        else if (e.Key == Windows.System.VirtualKey.Enter && (e.OriginalSource as ListViewItem)?.Content is PortResult row)
        {
            // As a double-click. Held down, it must not open tab after tab.
            if (!e.KeyStatus.WasKeyDown)
            {
                OpenIfWeb(row);
            }

            e.Handled = true;
        }
    }

    private void CopyPort_Click(object sender, RoutedEventArgs e)
    {
        if (PortFromTag(sender) is int port)
        {
            CopyText(port.ToString());
        }
    }

    private void CopyHostPort_Click(object sender, RoutedEventArgs e)
    {
        if (PortFromTag(sender) is int port)
        {
            CopyText($"{Host}:{port}");
        }
    }

    private void CopyService_Click(object sender, RoutedEventArgs e)
    {
        if (PortResultFromTag(sender) is { Service: { } service })
        {
            CopyText(service);
        }
    }

    private void CopyPortDetails_Click(object sender, RoutedEventArgs e)
    {
        if (PortResultFromTag(sender) is { } port)
        {
            ViewModel.CopyToClipboard(port.DetailsText(Host), $"Copied all details for {Host}:{port.Port}.");
        }
    }

    private void OpenWebPort_Click(object sender, RoutedEventArgs e)
    {
        if (PortResultFromTag(sender) is { } port)
        {
            OpenIfWeb(port);
        }
    }

    private void OpenOtherScheme_Click(object sender, RoutedEventArgs e)
    {
        if (PortResultFromTag(sender) is { OtherWebScheme: { } scheme } port)
        {
            PageHelpers.OpenInBrowser($"{scheme}://{Host}:{port.Port}");
        }
    }

    private void OpenIfWeb(PortResult port)
    {
        if (port.IsWebPort)
        {
            PageHelpers.OpenInBrowser(port.WebAddress(Host));
        }
    }

    private void CopyText(string text) => ViewModel.CopyToClipboard(text, $"Copied {text} to the clipboard.");

    // Keyboard -----------------------------------------------------------------

    private void FilterAccelerator_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        FilterBox.Focus(FocusState.Keyboard);
        FilterBox.SelectAll();
        args.Handled = true;
    }

    private void ScanAccelerator_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        if (ViewModel.ScanCommand.CanExecute(null))
        {
            ViewModel.ScanCommand.Execute(null);
            args.Handled = true;
        }
    }

    private void CancelAccelerator_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        if (ViewModel.IsScanning)
        {
            ViewModel.CancelCommand.Execute(null);
            args.Handled = true;
        }
    }

    private void CopyAccelerator_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        ViewModel.CopyResultsCommand.Execute(null);
        args.Handled = true;
    }

    // Layout -------------------------------------------------------------------

    public void SetWideLayout(bool wide)
    {
        wideLayout = wide;
        if (IsLoaded)
        {
            ApplyLayoutMode();
        }
    }

    private void ApplyLayoutMode() => PageHelpers.ApplyPagePadding(wideLayout, RootGrid);
}
