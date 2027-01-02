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

    /// <summary>From this page width on, the details are beside the table, which the default window allows.</summary>
    private const double DetailsBesideMinWidth = 1000;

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
        PageHelpers.PlaceSearchBox(ScanForm, FilterBox, besideMinWidth: 700);
        SizeChanged += (_, e) => ApplyDetailsMode(e.NewSize.Width);
        HostsList.AddHandler(PointerPressedEvent, new PointerEventHandler((_, _) => doubleClickedOn = null), handledEventsToo: true);
        HostsList.AddHandler(PointerReleasedEvent, new PointerEventHandler(HostsList_PointerReleased), handledEventsToo: true);
        DetailsPane.PortScan = ViewModel.PortScan;
        DetailsPane.OpenPortScanRequested += OpenPortScan;
        foreach (HostGroup group in ViewModel.HostGroups)
        {
            group.CollectionChanged += (_, _) =>
            {
                if (selected is not null && HostsList.SelectedItem is null)
                {
                    QueueReselect();
                }
            };
        }

        ViewModel.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message);
        ViewModel.PortScan.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message, "Slow scan");
        ViewModel.PortScan.Announce = message => Announcer.Say(StatusLine, message);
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
            else if (e.PropertyName == nameof(DiscoveryViewModel.IsScanning) && selected is not null && HostsList.SelectedItem is null)
            {
                QueueReselect();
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

    // Not by address: a device that was not seen can have that of another.
    private static HostResult? HostFromTag(object sender) => (sender as FrameworkElement)?.Tag as HostResult;

    private void HostsList_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (PageHelpers.DoubleTappedRow<HostResult>(e) is { } host)
        {
            if (e.PointerDeviceType == Microsoft.UI.Input.PointerDeviceType.Mouse)
            {
                doubleClickedOn = host;
            }
            else
            {
                ShowDetails(host);
            }
        }
    }

    /// <summary>Until the button is released. The next press clears it, in case that was missed.</summary>
    private HostResult? doubleClickedOn;

    /// <summary>
    /// A double-click is reported when the button goes down. Details that
    /// lie over the page would take its release for a click beside them,
    /// and close again.
    /// </summary>
    private void HostsList_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (doubleClickedOn is { } host)
        {
            doubleClickedOn = null;
            ShowDetails(host);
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
        else if (e.Key == Windows.System.VirtualKey.Enter && (e.OriginalSource as ListViewItem)?.Content is HostResult row)
        {
            ShowDetails(row);
            DetailsPane.FocusDetails();
            e.Handled = true;
        }
    }

    private void ScanPorts_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            ScanPorts(host);
        }
    }

    private void OpenPortScan_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            OpenPortScan(host);
        }
    }

    /// <summary>The button in the row, which reads "View ports" once there is a result.</summary>
    private void PortsButton_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is not { } host)
        {
            return;
        }

        if (host.HasScannedPorts || host.IsScanningPorts)
        {
            ShowDetails(host);
        }
        else
        {
            ScanPorts(host);
        }
    }

    /// <summary>Scans the device here, in its details, so that the list stays in view.</summary>
    private void ScanPorts(HostResult host)
    {
        ShowDetails(host);
        _ = ViewModel.PortScan.ScanAsync(host);
    }

    // Details ------------------------------------------------------------------

    /// <summary>
    /// The selected device. The list forgets its selection when it is sorted
    /// or filtered and when a scan starts again.
    /// </summary>
    private HostResult? selected;
    private bool isReselecting;

    private void HostsList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (HostsList.SelectedItem is HostResult host)
        {
            selected = host;
            DetailsPane.Host = host;
        }
        else if (!isReselecting)
        {
            // Either the user took the selection away, which takes Ctrl, or the list did.
            bool isThere = !ViewModel.IsRefilling && PageHelpers.IsDown(Windows.System.VirtualKey.Control) &&
                e.RemovedItems.OfType<HostResult>().Any(ViewModel.ListedHosts.Contains);
            selected = isThere ? null : selected;
            QueueReselect();
        }
    }

    /// <summary>Selects the device again once the list has settled, if it is still there.</summary>
    private void QueueReselect()
    {
        if (isReselecting)
        {
            return;
        }

        isReselecting = DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
        {
            isReselecting = false;
            if (HostsList.SelectedItem is null)
            {
                HostResult? host = selected is null ? null
                    : ViewModel.ListedHosts.FirstOrDefault(h => h == selected)
                        ?? ViewModel.ListedHosts.Where(IsProbablySelected).OrderByDescending(h => h.MacAddress == selected.MacAddress).FirstOrDefault();
                HostsList.SelectedItem = host;
                DetailsPane.Host = host;
            }
        });
    }

    /// <summary>
    /// After a new scan: whether a row is the device that was selected, by its
    /// address. One that was not seen may have lost that to another device,
    /// which only shows once the scan has identified it.
    /// </summary>
    private bool IsProbablySelected(HostResult row) =>
        row.IpAddress == selected!.IpAddress &&
        !ScanHistoryService.AreDifferent(row.MacAddress, selected.MacAddress) &&
        (!selected.IsMissing || row.HasMacAddress || !ViewModel.IsScanning);

    private void ShowDetails(HostResult host)
    {
        HostsList.SelectedItem = host;
        SetDetailsOpen(true);
    }

    private void SetDetailsOpen(bool open)
    {
        DetailsSplit.IsPaneOpen = open;
        DetailsButton.IsChecked = open;
        if (DetailsSplit.DisplayMode == SplitViewDisplayMode.Inline)
        {
            AppSettings.SetBool(AppSettings.DiscoveryShowDetails, open);
        }
    }

    /// <summary>
    /// Beside the page when there is room for both. Over the page it is only
    /// open until the next click, so that state is not remembered.
    /// </summary>
    private void ApplyDetailsMode(double pageWidth)
    {
        SplitViewDisplayMode mode = pageWidth >= DetailsBesideMinWidth
            ? SplitViewDisplayMode.Inline : SplitViewDisplayMode.Overlay;
        if (isDetailsModeSet && DetailsSplit.DisplayMode == mode)
        {
            return;
        }

        isDetailsModeSet = true;
        bool beside = mode == SplitViewDisplayMode.Inline;
        DetailsSplit.DisplayMode = mode;
        DetailsOverlayBackground.Visibility = beside ? Visibility.Collapsed : Visibility.Visible;
        DetailsSplit.IsPaneOpen = beside && AppSettings.GetBool(AppSettings.DiscoveryShowDetails);
        DetailsButton.IsChecked = DetailsSplit.IsPaneOpen;
    }

    private bool isDetailsModeSet;

    private void DetailsSplit_PaneOpened(SplitView sender, object args)
    {
        DetailsButton.IsChecked = true;
        DetailsPane.RefreshPorts();
    }

    private void DetailsSplit_PaneClosed(SplitView sender, object args) => DetailsButton.IsChecked = false;

    private void DetailsButton_Click(object sender, RoutedEventArgs e) =>
        SetDetailsOpen(DetailsButton.IsChecked == true);

    private void DetailsAccelerator_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        SetDetailsOpen(!DetailsSplit.IsPaneOpen);
        args.Handled = true;
    }

    private void ShowDetails_Click(object sender, RoutedEventArgs e)
    {
        if (HostFromTag(sender) is { } host)
        {
            ShowDetails(host);
        }
    }

    /// <summary>
    /// Esc cancels the port scan that shows here. Without one it goes back to
    /// the row that Enter came from, or else is left to the page.
    /// </summary>
    private void DetailsPane_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != Windows.System.VirtualKey.Escape)
        {
            return;
        }

        if (ViewModel.PortScan.IsScanningFor(DetailsPane.Host))
        {
            ViewModel.PortScan.CancelCommand.Execute(null);
            e.Handled = true;
            return;
        }

        if (DetailsSplit.DisplayMode == SplitViewDisplayMode.Overlay)
        {
            SetDetailsOpen(false);
            e.Handled = true;
        }

        if (HostsList.SelectedItem is { } host)
        {
            // A row that is scrolled away does not exist until it is back.
            HostsList.ScrollIntoView(host);
            HostsList.UpdateLayout();
            e.Handled |= (HostsList.ContainerFromItem(host) as Control)?.Focus(FocusState.Keyboard) == true;
        }
    }

    private void OpenPortScan(HostResult host)
    {
        var request = new PortScanRequest(host.IpAddress, host.CurrentMacAddress);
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
        else if (DetailsSplit.IsPaneOpen && ViewModel.PortScan.IsScanningFor(DetailsPane.Host))
        {
            ViewModel.PortScan.CancelCommand.Execute(null);
            args.Handled = true;
        }
    }

    private void CopyAccelerator_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        ViewModel.CopyResultsCommand.Execute(null);
        args.Handled = true;
    }

    // Layout -------------------------------------------------------------------

    /// <summary>
    /// Called by the shell with the window's logical width class. The fields
    /// wrap and the table scrolls on their own; only the page margins change.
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
