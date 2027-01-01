using System;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Navigation;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using NetScannerDesktop.ViewModels;

namespace NetScannerDesktop.Views;

/// <summary>
/// Host discovery page. The XAML binds to <see cref="ViewModel"/>; this
/// file handles the subnet box, context actions, and layout sizing.
/// </summary>
public sealed partial class DiscoveryPage : Page, IResponsivePage
{
    /// <summary>Below this width the host table scrolls sideways instead of squeezing its columns.</summary>
    private const double HostsTableMinWidth = 960;

    public DiscoveryViewModel ViewModel { get; } = new();

    // Last mode requested by the shell. Reapplied on Loaded so a page
    // opened while the window is already narrow starts compact.
    private bool wideLayout = true;

    public DiscoveryPage()
    {
        InitializeComponent();
        Loaded += (_, _) => ApplyLayoutMode();
        PageHelpers.FitTableToViewport(HostsTableScroller, HostsTable, HostsTableMinWidth);
        PageHelpers.HideWhenShort(HostsTableScroller, EmptyStateIcon);
        ViewModel.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message);
        ViewModel.SaveFileAsync = PageHelpers.SaveFileAsync;
        PageHelpers.FilterWhileTyping(SubnetBox, ViewModel.UpdateSuggestions);
        PageHelpers.KeepText(SubnetBox);
        ViewModel.Announce = message => Announcer.Say(StatusLine, message);

        // Subscribed for the page's lifetime (it is cached): a scan keeps
        // running while the user is on another page, and the badge is how
        // they see it progress.
        ViewModel.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(DiscoveryViewModel.HostCount))
            {
                UpdateBadge();
            }
        };
    }

    protected override async void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        await ViewModel.LoadAsync();
        ViewModel.RefreshHistoryForHosts();
        UpdateBadge();
    }

    private void UpdateBadge() => PageHelpers.Shell?.SetDiscoveryBadge(ViewModel.HostCount);

    private void FirstRunTipBar_Closed(InfoBar sender, InfoBarClosedEventArgs args) =>
        ViewModel.DismissFirstRunTip();

    // Subnet box ---------------------------------------------------------------

    private void SubnetBox_SuggestionChosen(AutoSuggestBox sender, AutoSuggestBoxSuggestionChosenEventArgs args)
    {
        if (args.SelectedItem is SubnetSuggestion suggestion)
        {
            ViewModel.Subnet = suggestion.Cidr;
        }
    }

    private void SubnetBox_QuerySubmitted(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        // Enter with a highlighted suggestion just fills it in; plain Enter scans.
        if (args.ChosenSuggestion is SubnetSuggestion suggestion)
        {
            ViewModel.Subnet = suggestion.Cidr;
        }
        else if (ViewModel.ScanCommand.CanExecute(null))
        {
            ViewModel.ScanCommand.Execute(null);
        }
    }

    // Host actions -------------------------------------------------------------

    private HostResult? HostFromTag(object sender) =>
        (sender as FrameworkElement)?.Tag is string ip
            ? ViewModel.Hosts.FirstOrDefault(h => h.IpAddress == ip)
            : null;

    private void HostsList_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        // Only opens the page: a double-click is too easily made to start a scan.
        if (PageHelpers.DoubleTappedRow<HostResult>(e) is { } host)
        {
            OpenPortScan(host, scan: false);
        }
    }

    private void Rows_ContextRequested(UIElement sender, ContextRequestedEventArgs e) =>
        PageHelpers.OpenRowMenu(e);

    // Preview: a row keeps Enter to itself.
    private void HostsList_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (PageHelpers.IsCopyShortcut(e) && PageHelpers.RowFor<HostResult>(e, HostsList) is { } host)
        {
            CopyIp(host);
            e.Handled = true;
        }
        else if (e.Key == Windows.System.VirtualKey.Enter)
        {
            enterPressedOn = (e.OriginalSource as ListViewItem)?.Content as HostResult;
        }
    }

    private HostResult? enterPressedOn;

    /// <summary>
    /// Enter opens a device as a double-click does, once it is released: held
    /// down, it would repeat on the Port scan page and start a scan there.
    /// </summary>
    private void HostsList_PreviewKeyUp(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter && enterPressedOn is { } host)
        {
            enterPressedOn = null;
            if ((e.OriginalSource as ListViewItem)?.Content == host)
            {
                OpenPortScan(host, scan: false);
                e.Handled = true;
            }
        }
    }

    private void ScanPorts_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            OpenPortScan(host, scan: true);
        }
    }

    private void ViewPorts_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            OpenPortScan(host, scan: false);
        }
    }

    /// <summary>The button in the row, which reads "View ports" once there is a result.</summary>
    private void PortsButton_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            OpenPortScan(host, scan: !host.HasScannedPorts);
        }
    }

    private void OpenPortScan(HostResult host, bool scan)
    {
        var request = new PortScanRequest(host.IpAddress, host.MacAddress, scan);
        if (PageHelpers.Shell is { } shell)
        {
            shell.NavigateToPortScan(request);
        }
        else
        {
            Frame.Navigate(typeof(PortScanPage), request);
        }
    }

    // Copy submenu: one entry per column, plus everything as labelled lines.

    private void CopyIp_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            CopyIp(host);
        }
    }

    private void CopyIp(HostResult host) =>
        ViewModel.CopyToClipboard(host.IpAddress, $"Copied {host.IpAddress} to the clipboard.");

    private void CopyName_Click(object sender, RoutedEventArgs e) => CopyField(sender, "name", h => h.Hostname);
    private void CopyMac_Click(object sender, RoutedEventArgs e) => CopyField(sender, "MAC address", h => h.MacAddress);
    private void CopyVendor_Click(object sender, RoutedEventArgs e) => CopyField(sender, "manufacturer", h => h.Vendor);
    private void CopyPorts_Click(object sender, RoutedEventArgs e) => CopyField(sender, "open ports", h => h.PortsDetail);

    private void CopyAll_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            ViewModel.CopyToClipboard(host.AllDetailsText, $"Copied all details for {host.IpAddress}.");
        }
    }

    private void CopyField(object sender, string what, Func<HostResult, string?> field)
    {
        if (HostFromTag(sender) is { } host && field(host) is { Length: > 0 } text)
        {
            ViewModel.CopyToClipboard(text, $"Copied {what} for {host.IpAddress}: {text}");
        }
    }

    /// <summary>Lists the web pages of the device, as known at this moment.</summary>
    private void RowMenu_Opening(object? sender, object e)
    {
        MenuFlyoutSubItem? pages = (sender as MenuFlyout)?.Items.OfType<MenuFlyoutSubItem>()
            .FirstOrDefault(item => item.Tag is HostResult);
        if (pages is null)
        {
            return;
        }

        pages.Items.Clear();
        foreach (string address in ((HostResult)pages.Tag).WebPages)
        {
            var item = new MenuFlyoutItem { Text = address };
            item.Click += (_, _) => PageHelpers.OpenInBrowser(address);
            pages.Items.Add(item);
        }
    }

    private void OpenHost_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            PageHelpers.OpenInBrowser($"http://{host.IpAddress}");
        }
    }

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

    private void LogBox_TextChanged(object sender, TextChangedEventArgs e) =>
        PageHelpers.ScrollLogToEnd(sender as TextBox);

    // Layout -------------------------------------------------------------------

    /// <summary>
    /// Called by the shell with the window's logical width class. The
    /// toolbar wraps and the table scrolls on their own; only the page
    /// margins change.
    /// </summary>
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
