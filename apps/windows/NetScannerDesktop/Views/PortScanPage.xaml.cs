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
    /// <summary>Static, as a row in the list cannot bind to the page.</summary>
    public static TableColumns Columns { get; } = TableColumns.ForPorts();

    public PortScanViewModel ViewModel { get; } = new();

    private bool wideLayout = true;

    public PortScanPage()
    {
        InitializeComponent();
        Loaded += (_, _) => ApplyLayoutMode();
        PageHelpers.SetUpColumns(Columns, AppSettings.PortColumns, PortsTableScroller, PortsTable, PortsHeader, PortsList);
        PageHelpers.HideWhenShort(PortsTableScroller, EmptyStateIcon);
        PageHelpers.PlaceSearchBox(ScanForm, FilterBox, besideMinWidth: 960);
        selection = new(PortsList, () => ViewModel.VisiblePorts, [ViewModel.VisiblePorts])
        {
            IsScanning = () => ViewModel.IsScanning,
            Scope = () => Host, // Port 80 of another host is not the same port.
            Key = port => port.Port.ToString(),
            Find = (_, rows) => rows.FirstOrDefault(),
        };
        selection.Changed += ports => PageHelpers.ShowSelectedCount(SelectedCount, ports.Count);
        ViewModel.ConfirmLargeScanAsync = message => PageHelpers.ConfirmLargeScanAsync(XamlRoot, message, "Slow scan");
        ViewModel.SaveFileAsync = PageHelpers.SaveFileAsync;
        PageHelpers.FilterWhileTyping(IpBox, ViewModel.UpdateSuggestions);
        PageHelpers.KeepText(IpBox, accepted: ViewModel.LoadSuggestion);
        ViewModel.Announce = message => Announcer.Say(StatusLine, message);
        PortsHeader.Announce = ViewModel.Announce;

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

    private readonly RowSelection<PortResult> selection;

    private void PortsList_DoubleTapped(object sender, DoubleTappedRoutedEventArgs e)
    {
        if (PageHelpers.DoubleTappedRow<PortResult>(e) is { } port)
        {
            OpenIfWeb(port);
        }
    }

    private void Rows_ContextRequested(UIElement sender, ContextRequestedEventArgs e) =>
        PageHelpers.OpenRowMenu<PortResult>(PortsList, e, RowMenu_Prepare);

    // Preview: a row keeps Enter to itself.
    private void PortsList_PreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (PageHelpers.IsCopyShortcut(e) && PageHelpers.RowsFor(e, selection) is { Count: > 0 } ports)
        {
            ViewModel.CopyRows(ports);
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

    /// <summary>What the open menu is for, as it was when it opened.</summary>
    private IReadOnlyList<PortResult> menuPorts = [];

    /// <summary>Above this, one click would fill the browser with tabs.</summary>
    private const int MaxPagesToOpen = 10;

    private void RowMenu_Prepare(PortResult row)
    {
        menuPorts = selection.RowsForMenu(row);
        bool isOne = menuPorts.Count == 1;
        int webPages = menuPorts.Count(p => p.IsWebPort);

        MenuCopyRows.Text = isOne ? "Whole row" : $"{menuPorts.Count:N0} rows";
        MenuCopyService.IsEnabled = menuPorts.Any(p => p.HasService);
        MenuOpen.Text = webPages > 1 ? $"Open {webPages} pages in browser" : "Open in browser";
        PageHelpers.ShowIf(webPages is > 0 and <= MaxPagesToOpen, MenuOpenSeparator, MenuOpen);
        PageHelpers.ShowIf(isOne && row.MayUseHttps, MenuOpenHttps);
        PageHelpers.ShowIf(isOne && row.MayUseHttp, MenuOpenHttp);
    }

    private void CopyRows_Click(object sender, RoutedEventArgs e) => ViewModel.CopyRows(menuPorts);

    private void CopyPort_Click(object sender, RoutedEventArgs e) =>
        ViewModel.CopyLines(menuPorts, "port numbers", p => p.Port.ToString());

    private void CopyHostPort_Click(object sender, RoutedEventArgs e) =>
        ViewModel.CopyLines(menuPorts, "host:port lines", p => $"{Host}:{p.Port}");

    private void CopyService_Click(object sender, RoutedEventArgs e) =>
        ViewModel.CopyLines(menuPorts, "services", p => p.Service);

    private void CopyPortDetails_Click(object sender, RoutedEventArgs e) => ViewModel.CopyAllDetails(menuPorts);

    private void OpenMenuPorts_Click(object sender, RoutedEventArgs e)
    {
        foreach (PortResult port in menuPorts)
        {
            OpenIfWeb(port);
        }
    }

    private void OpenWebPort_Click(object sender, RoutedEventArgs e)
    {
        if ((sender as FrameworkElement)?.Tag is PortResult port)
        {
            OpenIfWeb(port);
        }
    }

    private void OpenOtherScheme_Click(object sender, RoutedEventArgs e)
    {
        if (menuPorts is [{ OtherWebScheme: { } scheme } port])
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
