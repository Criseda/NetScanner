using System.Collections.Generic;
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
    /// <summary>From this page width on, the details are beside the table, which the default window allows.</summary>
    private const double DetailsBesideMinWidth = 1000;

    /// <summary>Static, as a row in the list cannot bind to the page.</summary>
    public static TableColumns Columns { get; } = TableColumns.ForDevices();

    public DiscoveryViewModel ViewModel { get; } = new();

    // Last mode requested by the shell. Reapplied on Loaded so a page
    // opened while the window is already narrow starts compact.
    private bool wideLayout = true;

    public DiscoveryPage()
    {
        InitializeComponent();
        Loaded += (_, _) => ApplyLayoutMode();
        PageHelpers.SetUpColumns(Columns, AppSettings.DiscoveryColumns, HostsTableScroller, HostsTable, HostsHeader, HostsList);
        PageHelpers.HideWhenShort(HostsTableScroller, EmptyStateIcon);
        PageHelpers.PlaceSearchBox(ScanForm, FilterBox, besideMinWidth: 700);
        SizeChanged += (_, e) => ApplyDetailsMode(e.NewSize.Width);
        HostsList.AddHandler(PointerPressedEvent, new PointerEventHandler((_, _) => doubleClickedOn = null), handledEventsToo: true);
        HostsList.AddHandler(PointerReleasedEvent, new PointerEventHandler(HostsList_PointerReleased), handledEventsToo: true);
        DetailsPane.PortScan = ViewModel.PortScan;
        DetailsPane.OpenPortScanRequested += OpenPortScan;
        selection = new(HostsList, () => ViewModel.ListedHosts, ViewModel.HostGroups)
        {
            IsScanning = () => ViewModel.IsScanning,
            Key = host => host.IpAddress,
            Find = (host, rows) => rows.Where(row => IsProbably(host, row))
                .OrderByDescending(row => row.MacAddress == host.MacAddress).FirstOrDefault(),
        };
        selection.Changed += DetailsPane.ShowSelection;
        selection.Changed += hosts => PageHelpers.ShowSelectedCount(SelectedCount, hosts.Count);

        ViewModel.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message);
        ViewModel.PortScan.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message, "Slow scan");
        ViewModel.PortScan.Announce = message => Announcer.Say(StatusLine, message);
        ViewModel.SaveFileAsync = PageHelpers.SaveFileAsync;
        PageHelpers.FilterWhileTyping(SubnetBox, ViewModel.UpdateSuggestions);
        PageHelpers.KeepText(SubnetBox);
        ViewModel.Announce = message => Announcer.Say(StatusLine, message);
        HostsHeader.Announce = ViewModel.Announce;

        // Subscribed for the page's lifetime (it is cached): a scan keeps
        // running while the user is on another page, and the badge is how
        // they see it progress.
        ViewModel.PropertyChanged += (_, e) =>
        {
            if (e.PropertyName == nameof(DiscoveryViewModel.HostCount))
            {
                UpdateBadge();
            }
            else if (e.PropertyName == nameof(DiscoveryViewModel.IsScanning))
            {
                selection.RestoreMissing();
            }
        };
    }

    protected override async void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        await ViewModel.LoadAsync();
        await ViewModel.RefreshHistoryForHostsAsync();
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
        PageHelpers.OpenRowMenu<HostResult>(HostsList, e, RowMenu_Prepare);

    // Preview: a row keeps Enter to itself.
    private void HostsList_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (PageHelpers.IsCopyShortcut(e) && PageHelpers.RowsFor(e, selection) is { Count: > 0 } hosts)
        {
            ViewModel.CopyRows(hosts);
            e.Handled = true;
        }
        else if (e.Key == Windows.System.VirtualKey.Enter && (e.OriginalSource as ListViewItem)?.Content is HostResult row)
        {
            ShowDetails(row);
            DetailsPane.FocusDetails();
            e.Handled = true;
        }
    }

    private void ScanPorts_Click(object sender, RoutedEventArgs e) => ScanPorts(menuHosts[0]);

    private void OpenPortScan_Click(object sender, RoutedEventArgs e) => OpenPortScan(menuHosts[0]);

    /// <summary>The button in the row, which reads "View ports" once there is a result.</summary>
    private void PortsButton_Click(object sender, RoutedEventArgs e)
    {
        // Not by address: a device that was not seen can have that of another.
        if ((sender as FrameworkElement)?.Tag is not HostResult host)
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

    private readonly RowSelection<HostResult> selection;

    /// <summary>
    /// After a new scan: whether a row is the device that was selected, by its
    /// address. One that was not seen may have lost that to another device,
    /// which only shows once the scan has identified it.
    /// </summary>
    private bool IsProbably(HostResult selected, HostResult row) =>
        row.IpAddress == selected.IpAddress &&
        !ScanHistoryService.AreDifferent(row.MacAddress, selected.MacAddress) &&
        (!selected.IsMissing || row.HasMacAddress || !ViewModel.IsScanning);

    private void ShowDetails(HostResult host)
    {
        selection.SelectOnly(host);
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
        DetailsCard.Visibility = beside ? Visibility.Visible : Visibility.Collapsed;
        DetailsContent.Margin = beside ? DetailsCardMargin : default;
        DetailsSplit.IsPaneOpen = beside && AppSettings.GetBool(AppSettings.DiscoveryShowDetails);
        DetailsButton.IsChecked = DetailsSplit.IsPaneOpen;
    }

    private bool isDetailsModeSet;

    /// <summary>In line with the panels of the page.</summary>
    public static Thickness DetailsCardMargin { get; } = new(0, 8, 24, 10);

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

    private void ShowDetails_Click(object sender, RoutedEventArgs e) => ShowDetails(menuHosts[0]);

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

        if (selection.Rows is [var host, ..])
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

    // Menu of the rows -----------------------------------------------------------

    /// <summary>What the open menu is for, as it was when it opened.</summary>
    private IReadOnlyList<HostResult> menuHosts = [];

    private void RowMenu_Prepare(HostResult row)
    {
        menuHosts = selection.RowsForMenu(row);
        HostResult? only = menuHosts.Count == 1 ? row : null;

        // One port scan at a time, and the details are of one device.
        PageHelpers.ShowIf(only is not null, MenuScanPorts, MenuShowDetails, MenuOpenPortScan);

        MenuCopyRows.Text = only is not null ? "Whole row" : $"{menuHosts.Count:N0} rows";
        MenuCopyName.IsEnabled = menuHosts.Any(h => h.HasHostname);
        MenuCopyMac.IsEnabled = menuHosts.Any(h => h.HasMacAddress);
        MenuCopyVendor.IsEnabled = menuHosts.Any(h => h.HasVendor);
        MenuCopyPorts.IsEnabled = menuHosts.Any(h => h.HasOpenPorts);

        PageHelpers.ShowIf(only?.HasBrowserEntry == true, MenuOpenSeparator);
        PageHelpers.ShowIf(only?.MayHaveWebPage == true, MenuOpen);
        PageHelpers.ShowIf(only?.HasWebPages == true, MenuOpenPages);
        MenuOpenPages.Items.Clear();
        foreach (string address in only?.WebPages ?? [])
        {
            var item = new MenuFlyoutItem { Text = address };
            item.Click += (_, _) => PageHelpers.OpenInBrowser(address);
            MenuOpenPages.Items.Add(item);
        }
    }

    private void CopyRows_Click(object sender, RoutedEventArgs e) => ViewModel.CopyRows(menuHosts);
    private void CopyIp_Click(object sender, RoutedEventArgs e) => ViewModel.CopyField(menuHosts, "IP address", h => h.IpAddress);
    private void CopyName_Click(object sender, RoutedEventArgs e) => ViewModel.CopyField(menuHosts, "name", h => h.Hostname);
    private void CopyMac_Click(object sender, RoutedEventArgs e) => ViewModel.CopyField(menuHosts, "MAC address", h => h.MacAddress);
    private void CopyVendor_Click(object sender, RoutedEventArgs e) => ViewModel.CopyField(menuHosts, "manufacturer", h => h.Vendor);
    private void CopyPorts_Click(object sender, RoutedEventArgs e) => ViewModel.CopyField(menuHosts, "open ports", h => h.PortsDetail);
    private void CopyAll_Click(object sender, RoutedEventArgs e) => ViewModel.CopyAllDetails(menuHosts);

    private void OpenHost_Click(object sender, RoutedEventArgs e) =>
        PageHelpers.OpenInBrowser($"http://{menuHosts[0].IpAddress}");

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
