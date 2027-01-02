using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.Linq;
using System.Net.NetworkInformation;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.ViewModels;

/// <summary>
/// Port scan page: runs <c>ns -p</c> for one host and streams open ports.
/// Mirrors <see cref="DiscoveryViewModel"/> on purpose so both pages read
/// the same way.
/// </summary>
public sealed partial class PortScanViewModel : ScanViewModelBase
{
    private static readonly IComparer<PortResult> ByPort =
        Comparer<PortResult>.Create((a, b) => a.Port.CompareTo(b.Port));

    private readonly FilteredSortedView<PortResult> portView = new(ByPort);

    /// <summary>Port range used until the user picks another, here or in Settings.</summary>
    public const string DefaultPortRange = "1-65535";

    /// <summary>Range presets offered next to the port range box.</summary>
    public static IReadOnlyList<PortRangePreset> Presets { get; } =
    [
        new("Well-known ports", "1-1024"),
        new("All ports", "1-65535"),
    ];

    public PortScanViewModel() : this(new NetScannerService())
    {
    }

    public PortScanViewModel(INetScannerService scanner) : base(scanner, defaultSortColumn: "port")
    {
        StatusText = "Enter a host to start.";
        VisiblePorts.CollectionChanged += (_, _) => NotifyEmptyStateChanged();

        ScanHistoryService.Shared.HistoryCleared += () =>
        {
            UpdateSuggestions(string.Empty);
            if (!IsScanning)
            {
                ClearPorts();
                resultTarget = null;
                isOffNetwork = false;
                NotifyEmptyStateChanged();
                StatusText = "History cleared.";
            }
        };
    }

    // Results ----------------------------------------------------------------

    /// <summary>Every open port of the shown result.</summary>
    public IReadOnlyList<PortResult> OpenPorts => portView.Source;

    /// <summary>Open ports matching the filter, in the chosen order. Bind the list to this.</summary>
    public ObservableCollection<PortResult> VisiblePorts => portView.View;

    public int PortCount => OpenPorts.Count;

    public string PortCountTitle => PortCount == 1 ? "1 open port" : $"{PortCount:N0} open ports";

    private void AddPort(PortResult port)
    {
        if (OpenPorts.All(p => p.Port != port.Port))
        {
            portView.Add(port);
            OnPropertyChanged(nameof(PortCount));
            OnPropertyChanged(nameof(PortCountTitle));
        }
    }

    private void ClearPorts()
    {
        portView.Clear();
        OnPropertyChanged(nameof(PortCount));
        OnPropertyChanged(nameof(PortCountTitle));
    }

    [ObservableProperty]
    private string filterText = string.Empty;

    partial void OnFilterTextChanged(string value)
    {
        string f = value.Trim();
        portView.SetFilter(f.Length == 0 ? _ => true : p => p.Matches(f));
    }

    protected override string ColumnName(string column) => column == "iana" ? "IANA name" : column;

    protected override void ApplySort() => portView.SetComparer(PortComparer(SortColumn, SortDescending));

    /// <summary>Comparer for a Port scan table column; blank cells last, ties by port number.</summary>
    internal static IComparer<PortResult> PortComparer(string column, bool descending) => column switch
    {
        "service" => TableSort.ByText<PortResult>(p => p.Service, descending, ByPort),
        "category" => TableSort.ByText<PortResult>(p => p.CategoryLabel, descending, ByPort),
        "iana" => TableSort.ByText<PortResult>(p => p.Iana, descending, ByPort),
        "description" => TableSort.ByText<PortResult>(p => p.Description, descending, ByPort),
        _ => TableSort.ByValue<PortResult, int>(p => p.Port, descending),
    };

    // Form -----------------------------------------------------------------

    [ObservableProperty]
    private string ipAddress = string.Empty;

    [ObservableProperty]
    private string portRange = DefaultPortRange;

    /// <summary>
    /// NumberBox value; NaN (cleared box) is Auto: no <c>--timeout</c>, so
    /// the engine learns the wait from the host's answers.
    /// </summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(OptionsText), nameof(OptionsLabel))]
    private double timeoutMs = double.NaN;

    /// <summary>On the Options button: a timeout is not seen otherwise, and it can make a scan slow.</summary>
    public string OptionsText => TimeoutArgument is int ms ? $"Timeout {ms:N0} ms" : "Options";

    public string OptionsLabel => TimeoutArgument is int ms ? $"Scan options, timeout {ms:N0} ms" : "Scan options";

    /// <summary>
    /// The hosts on the Discovery page to pick one from, without those of a
    /// network this computer has left: another device can have the address now.
    /// </summary>
    public static Func<IEnumerable<HostResult>> FoundHosts { get; set; } = () => [];

    public ObservableCollection<HostSuggestion> HostSuggestions { get; } = new();

    /// <summary>
    /// Fills the host box dropdown. An empty filter lists everything, so
    /// focusing the box shows all known hosts at once.
    /// </summary>
    public void UpdateSuggestions(string filter)
    {
        HostSuggestions.Clear();
        foreach (HostSuggestion item in HostSuggestion.For(FoundHosts(), AppSettings.GetRecent(AppSettings.PortRecent), filter))
        {
            HostSuggestions.Add(item);
        }
    }

    /// <summary>
    /// Opens a host from the dropdown, as Discovery does, but keeps the ports
    /// that were typed or chosen in the form and not scanned yet.
    /// </summary>
    public void LoadSuggestion(string ip)
    {
        string? chosen = PortRange != filledRange && !string.IsNullOrWhiteSpace(PortRange) ? PortRange : null;
        LoadTargetIp(ip, FoundHosts().FirstOrDefault(h => h.IpAddress == ip)?.CurrentMacAddress);
        if (chosen is not null)
        {
            PortRange = chosen;
        }
    }

    /// <summary>The last range that the app filled in or scanned, to tell it from a new one of the user.</summary>
    private string filledRange = DefaultPortRange;

    private void FillRange(string range)
    {
        filledRange = range;
        PortRange = range;
    }

    public string PortEstimateText
    {
        get
        {
            if (!NetworkValidation.TryParsePortRange(PortRange, out int start, out int end, out _))
            {
                return "One port, or the first and last, from 1 to 65535.";
            }

            int n = end - start + 1;
            return $"{n:N0} {(n == 1 ? "port" : "ports")} will be probed.";
        }
    }

    // Empty state ------------------------------------------------------------

    /// <summary>
    /// The host the listed ports belong to, from the moment its scan starts
    /// (or its history is loaded); null before any.
    /// </summary>
    private string? resultTarget;

    /// <summary>How the scan of <see cref="resultTarget"/> ended; null while it runs.</summary>
    private ScanOutcome? resultOutcome;

    /// <summary>
    /// The host of the scan has answered nothing, and is on no network of this
    /// PC: why there are no ports. False again once it answers.
    /// </summary>
    private bool isOffNetwork;

    private string OffNetworkText => $"{resultTarget} has not answered, and this PC is not on its network. It may be out of reach.";

    public bool ShowEmptyState => !IsScanning && VisiblePorts.Count == 0;

    /// <summary>
    /// The column headings: from the start of a scan, so that the first row
    /// does not jump, and also when a filter hides every row.
    /// </summary>
    public bool ShowHeadings => !ShowEmptyState || IsFilteredOut;

    private bool IsFilteredOut => PortCount > 0;

    public string EmptyStateGlyph => IsFilteredOut ? "" : resultTarget is null ? "" : "";

    public string EmptyStateTitle => IsFilteredOut ? "No matching ports"
        : resultTarget is null ? "Ready to scan ports"
        : resultOutcome switch
        {
            ScanOutcome.Cancelled => "Scan stopped",
            ScanOutcome.Failed => "Scan failed",
            _ when isOffNetwork => "No answer",
            _ => "No open ports found",
        };

    public string EmptyStateMessage => IsFilteredOut
        ? $"None of the {PortCountTitle} match “{FilterText.Trim()}”."
        : resultTarget is null
            ? "See which services a device offers. Enter a host, or pick one from Discovery. All 65,535 ports usually take well under a minute."
            : resultOutcome switch
            {
                not ScanOutcome.Failed when isOffNetwork => $"{OffNetworkText} Connect to its network and scan again.",
                ScanOutcome.Cancelled => $"The scan of {resultTarget} stopped before it found an open port. Press Scan to run it again.",
                ScanOutcome.Failed => $"The scan of {resultTarget} could not finish. Press Scan to try again.",
                _ => $"Every port scanned on {resultTarget} was closed or filtered. Try a wider range, or a longer timeout on slow links.",
            };

    private void NotifyEmptyStateChanged()
    {
        OnPropertyChanged(nameof(ShowEmptyState));
        OnPropertyChanged(nameof(ShowHeadings));
        OnPropertyChanged(nameof(EmptyStateGlyph));
        OnPropertyChanged(nameof(EmptyStateTitle));
        OnPropertyChanged(nameof(EmptyStateMessage));
    }

    protected override void OnScanStateChanged()
    {
        ScanCommand.NotifyCanExecuteChanged();
        OnPropertyChanged(nameof(CanScanOrStop));
        NotifyEmptyStateChanged();
    }

    // Validation -------------------------------------------------------------

    public string IpErrorText =>
        string.IsNullOrWhiteSpace(IpAddress) || NetworkValidation.IsValidIpv4(IpAddress)
            ? string.Empty
            : "Enter a valid IPv4 address, e.g. 192.168.1.1.";

    public bool HasIpError => !string.IsNullOrEmpty(IpErrorText);

    public string PortRangeErrorText =>
        string.IsNullOrWhiteSpace(PortRange) || NetworkValidation.TryParsePortRange(PortRange, out _, out _, out string error)
            ? string.Empty
            : error;

    public bool HasPortRangeError => !string.IsNullOrEmpty(PortRangeErrorText);

    /// <summary>Engine value for --timeout: null (Auto) when the box is cleared.</summary>
    private int? TimeoutArgument => double.IsNaN(TimeoutMs) ? null : (int)Math.Clamp(TimeoutMs, 1, 60000);

    public bool CanScan => !IsScanning
        && !IsEngineMissing
        && !string.IsNullOrWhiteSpace(IpAddress)
        && !string.IsNullOrWhiteSpace(PortRange)
        && !HasIpError
        && !HasPortRangeError;

    public bool CanScanOrStop => IsScanning || CanScan;

    partial void OnIpAddressChanged(string value)
    {
        ScanCommand.NotifyCanExecuteChanged();
        OnPropertyChanged(nameof(CanScanOrStop));
        OnPropertyChanged(nameof(IpErrorText));
        OnPropertyChanged(nameof(HasIpError));
    }

    partial void OnPortRangeChanged(string value)
    {
        ScanCommand.NotifyCanExecuteChanged();
        OnPropertyChanged(nameof(CanScanOrStop));
        OnPropertyChanged(nameof(PortEstimateText));
        OnPropertyChanged(nameof(PortRangeErrorText));
        OnPropertyChanged(nameof(HasPortRangeError));
    }

    // Commands ----------------------------------------------------------------

    [RelayCommand]
    private void ApplyPreset(string range) => PortRange = range;

    [RelayCommand(CanExecute = nameof(CanScan))]
    private async Task ScanAsync()
    {
        if (!NetworkValidation.TryParsePortRange(PortRange, out int start, out int end, out string error))
        {
            ShowNotice(error, InfoBarSeverity.Warning);
            return;
        }

        int? timeout = TimeoutArgument;
        if (!await ConfirmSlowScanAsync(PortRange))
        {
            StatusText = "Slow scan not started.";
            return;
        }

        string target = NetworkValidation.NormalizeIpv4(IpAddress) ?? IpAddress.Trim();
        resultTarget = target;
        resultOutcome = null;
        isOffNetwork = false;
        string range = NetworkValidation.FormatPortRange(start, end);
        filledRange = PortRange; // Used now, so the next host need not keep it.
        AppSettings.SetString(AppSettings.PortIp, target);
        AppSettings.SetString(AppSettings.PortRange, range);
        AppSettings.SetString(AppSettings.PortTimeout, timeout?.ToString(CultureInfo.InvariantCulture) ?? string.Empty);
        AppSettings.PushRecent(AppSettings.PortRecent, target);

        int clearCount = ScanHistoryService.Shared.ClearCount;
        var portProgress = Callbacks.Create<PortResult>(port =>
        {
            AddPort(port);
            RefreshProgress();
        });
        var offNetwork = Callbacks.Create<bool>(isOff =>
        {
            isOffNetwork = isOff;
            if (isOff)
            {
                ShowNotice($"{OffNetworkText} You can stop the scan.", InfoBarSeverity.Warning);
            }
            else
            {
                HideNotice();
            }
        });

        resultOutcome = await RunScanAsync(
            ClearPorts,
            elapsed => CurrentProgress is null
                ? $"Scanning {target} • {FormatElapsed(elapsed)} • {PortCountTitle}…"
                : $"Scanning {target} • {ProgressStatusPart(withRemaining: true)} • {FormatElapsed(elapsed)} • {PortCountTitle}…",
            async (token, stopwatch) =>
            {
                using PlaceWatch place = await PlaceWatch.StartAsync(target);
                PortScanResult result = await Scanner.ScanPortsAsync(
                    target, start, end, portProgress, Callbacks.Create<string>(AppendLogLine), token, timeout,
                    Callbacks.Create<ScanProgress>(ReportScanProgress), offNetwork);

                string total = FormatElapsed(stopwatch.Elapsed);
                HostPlace? stayed = await place.StayedAsync();
                StatusText = isOffNetwork ? $"No answer from {target} ({range}, {total})."
                    : result.OpenPorts.Count == 0 ? $"No open ports on {target} ({range}, {total})."
                    : $"{PortCountTitle} on {target} ({range}, {total}).";

                // Silence from out of reach says nothing about the device's ports.
                if (stayed is { } at && !isOffNetwork)
                {
                    ScanHistoryService.Shared.Record(target, at, range, OpenPorts, clearCount);
                }
            },
            elapsed => CurrentProgress is { } at
                ? $"Stopped after {FormatElapsed(elapsed)} at {at.Text} of {range} — {PortCountTitle} found."
                : $"Stopped after {FormatElapsed(elapsed)} — {PortCountTitle} found.");

        if (isOffNetwork && resultOutcome != ScanOutcome.Failed)
        {
            HideNotice(); // The empty page says it from here on.
        }

        NotifyEmptyStateChanged();
    }

    /// <summary>The host the listed ports belong to (the box may have been edited since the scan).</summary>
    public string ResultHost => resultTarget ?? IpAddress.Trim();

    // Copy button: the main part copies the port numbers; its dropdown
    // offers host:port lines and the whole table. All act on the visible rows.

    [RelayCommand]
    private void CopyResults()
    {
        if (VisiblePorts.Count > 0)
        {
            CopyToClipboard(string.Join(", ", VisiblePorts.Select(p => p.Port)),
                $"Copied {VisiblePorts.Count:N0} ports to the clipboard.");
        }
    }

    [RelayCommand]
    private void CopyHostPorts()
    {
        if (VisiblePorts.Count > 0)
        {
            CopyToClipboard(string.Join(Environment.NewLine, VisiblePorts.Select(p => $"{ResultHost}:{p.Port}")),
                $"Copied {VisiblePorts.Count:N0} host:port lines to the clipboard.");
        }
    }

    [RelayCommand]
    private void CopyTable()
    {
        if (VisiblePorts.Count > 0)
        {
            CopyToClipboard(PortResult.FormatTable(ResultHost, VisiblePorts),
                $"Copied a table of {VisiblePorts.Count:N0} ports to the clipboard.");
        }
    }

    // The selected rows, or those of the row menu.

    /// <summary>As the table, so that they paste into the cells of a spreadsheet.</summary>
    public void CopyRows(IReadOnlyList<PortResult> ports) =>
        CopyToClipboard(PortResult.FormatTable(ResultHost, ports), $"Copied {NamesOf(ports)} to the clipboard.");

    /// <summary>One value per line, of the ports that have one.</summary>
    public void CopyLines(IReadOnlyList<PortResult> ports, string what, Func<PortResult, string?> value)
    {
        List<string> values = ports.Select(value).OfType<string>().ToList();
        if (values.Count > 0)
        {
            CopyToClipboard(
                TextTable.Column(values),
                values.Count == 1 ? $"Copied {values[0]} to the clipboard." : $"Copied {values.Count:N0} {what} to the clipboard.");
        }
    }

    public void CopyAllDetails(IReadOnlyList<PortResult> ports) =>
        CopyToClipboard(
            string.Join(Environment.NewLine + Environment.NewLine, ports.Select(p => p.DetailsText(ResultHost))),
            $"Copied all details for {NamesOf(ports)}.");

    private string NamesOf(IReadOnlyList<PortResult> ports) =>
        ports.Count == 1 ? $"{ResultHost}:{ports[0].Port}" : $"{ports.Count:N0} ports";

    [RelayCommand]
    private async Task ExportCsvAsync()
    {
        if (VisiblePorts.Count == 0)
        {
            ShowNotice("Nothing to export yet — run a scan first.", InfoBarSeverity.Warning);
            return;
        }

        await SaveCsvAsync("ports", PortResult.FormatCsv(ResultHost, VisiblePorts), $"{VisiblePorts.Count:N0} ports");
    }

    /// <summary>
    /// Loads a target IP, restoring any previously scanned open ports from history
    /// or resetting to an empty ready state if this IP has not been scanned yet.
    /// A running scan is left alone: looking at a result must not end it.
    /// </summary>
    public void LoadTargetIp(string ip, string? macAddress = null) => LoadTargetIp(ip, macAddress, isSecondLook: false);

    private void LoadTargetIp(string ip, string? macAddress, bool isSecondLook)
    {
        if (string.IsNullOrWhiteSpace(ip))
        {
            return;
        }

        string cleanIp = NetworkValidation.NormalizeIpv4(ip) ?? ip.Trim();
        if (IsScanning)
        {
            if (cleanIp != resultTarget)
            {
                ShowNotice(
                    $"{cleanIp} was not opened, because the scan of {resultTarget} was still running. " +
                    "Open it again once that is done.",
                    InfoBarSeverity.Informational);
            }

            return;
        }

        if (!IsEngineMissing)
        {
            HideNotice();
        }

        IpAddress = cleanIp;
        ClearPorts();
        isOffNetwork = false;

        HostPlace place = NetworkSnapshot.Latest.PlaceOf(cleanIp);
        place = place with { Mac = macAddress ?? place.Mac };
        if (ScanHistoryService.Shared.TryGet(cleanIp, place, out var history))
        {
            foreach (PortResult port in history.OpenPorts)
            {
                AddPort(port);
            }

            if (!string.IsNullOrEmpty(history.PortRange))
            {
                FillRange(history.PortRange);
            }

            resultTarget = cleanIp;
            resultOutcome = ScanOutcome.Finished;
            StatusText = $"Showing the scan from {history.ScannedAt:g}. Press Scan to refresh.";
        }
        else
        {
            FillRange(RangeFromSettings);
            resultTarget = null;
            StatusText = $"Ready to scan {cleanIp}. Press Scan or F5.";
            if (!isSecondLook)
            {
                _ = LookAgainAsync(cleanIp, macAddress);
            }
        }

        NotifyEmptyStateChanged();
    }

    /// <summary>
    /// Shows a saved result that was not found because this computer has just
    /// joined the network of the host: what is known of the networks follows
    /// after a moment. Not if the form was used since.
    /// </summary>
    private async Task LookAgainAsync(string ip, string? macAddress)
    {
        HostPlace before = NetworkSnapshot.Latest.PlaceOf(ip);
        try
        {
            await NetworkSnapshot.ReadAsync();
        }
        catch (NetworkInformationException)
        {
            return; // The adapters are changing right now.
        }

        if (NetworkSnapshot.Latest.PlaceOf(ip).Network != before.Network &&
            !IsScanning && resultTarget is null && IpAddress == ip && PortRange == filledRange)
        {
            LoadTargetIp(ip, macAddress, isSecondLook: true);
        }
    }

    /// <summary>
    /// Asks before a really slow scan; true to go ahead. Progress, time left
    /// and Cancel already cover a normal one, even of all 65,535 ports. Only a
    /// fixed timeout can make one that slow.
    /// </summary>
    private async Task<bool> ConfirmSlowScanAsync(string range) =>
        ConfirmLargeScanAsync is null ||
        !NetworkValidation.TryParsePortRange(range, out int start, out int end, out _) ||
        ScanEstimate.SlowPortScanWarning(end - start + 1, TimeoutArgument) is not { } warning ||
        await ConfirmLargeScanAsync(warning);

    private static string RangeFromSettings =>
        AppSettings.GetString(AppSettings.DefaultPortRange, DefaultPortRange);

    private bool loaded;

    /// <summary>
    /// Restore the last session once. The page is cached, so this
    /// must never run again over the user's edits.
    /// </summary>
    public async Task LoadAsync()
    {
        if (loaded)
        {
            return;
        }

        loaded = true;
        string savedTimeout = AppSettings.GetString(AppSettings.PortTimeout);
        if (string.IsNullOrWhiteSpace(savedTimeout))
        {
            savedTimeout = AppSettings.GetString(AppSettings.DefaultTimeout);
        }

        TimeoutMs = double.TryParse(savedTimeout, NumberStyles.Integer, CultureInfo.InvariantCulture, out double t)
            ? t
            : double.NaN;

        // A Discovery handoff may already have set the target.
        if (string.IsNullOrWhiteSpace(IpAddress))
        {
            string savedIp = AppSettings.GetString(AppSettings.PortIp);
            if (!string.IsNullOrWhiteSpace(savedIp))
            {
                LoadTargetIp(savedIp);
            }
            else
            {
                FillRange(RangeFromSettings);
            }
        }

        await ProbeEngineAsync();
    }
}

/// <summary>A named port range for the presets menu.</summary>
public sealed record PortRangePreset(string Name, string Range)
{
    public string Display => $"{Name} ({Range})";
}
