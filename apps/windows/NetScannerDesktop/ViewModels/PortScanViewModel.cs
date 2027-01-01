using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.Linq;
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
        LoadTargetIp(ip, FoundHosts().FirstOrDefault(h => h.IpAddress == ip)?.MacAddress);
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
            ScanOutcome.Cancelled => "Scan cancelled",
            ScanOutcome.Failed => "Scan failed",
            _ => "No open ports found",
        };

    public string EmptyStateMessage => IsFilteredOut
        ? $"None of the {PortCountTitle} match “{FilterText.Trim()}”."
        : resultTarget is null
            ? "Enter a host, or pick one from Discovery, to probe it for open TCP services."
            : resultOutcome switch
            {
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

    partial void OnIpAddressChanged(string value)
    {
        ScanCommand.NotifyCanExecuteChanged();
        OnPropertyChanged(nameof(IpErrorText));
        OnPropertyChanged(nameof(HasIpError));
    }

    partial void OnPortRangeChanged(string value)
    {
        ScanCommand.NotifyCanExecuteChanged();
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
        bool confirmed = slowScanConfirmed;
        slowScanConfirmed = false;
        if (!confirmed && !await ConfirmSlowScanAsync(PortRange))
        {
            StatusText = "Slow scan not started.";
            return;
        }

        latestRequest++;
        string target = NetworkValidation.NormalizeIpv4(IpAddress) ?? IpAddress.Trim();
        resultTarget = target;
        resultOutcome = null;
        string range = NetworkValidation.FormatPortRange(start, end);
        filledRange = PortRange; // Used now, so the next host need not keep it.
        AppSettings.SetString(AppSettings.PortIp, target);
        AppSettings.SetString(AppSettings.PortRange, range);
        AppSettings.SetString(AppSettings.PortTimeout, timeout?.ToString(CultureInfo.InvariantCulture) ?? string.Empty);
        AppSettings.PushRecent(AppSettings.PortRecent, target);

        using var route = new RouteWatch(target);
        string? network = NetworkSnapshot.Read().PlaceOf(target).Network;
        var portProgress = Callbacks.Create<PortResult>(port =>
        {
            AddPort(port);
            RefreshProgress();
        });

        resultOutcome = await RunScanAsync(
            ClearPorts,
            elapsed => CurrentProgress is null
                ? $"Scanning {target} • {FormatElapsed(elapsed)} • {PortCountTitle}…"
                : $"Scanning {target} • {ProgressStatusPart(withRemaining: true)} • {FormatElapsed(elapsed)} • {PortCountTitle}…",
            async (token, stopwatch) =>
            {
                PortScanResult result = await Scanner.ScanPortsAsync(
                    target, start, end, portProgress, Callbacks.Create<string>(AppendLogLine), token, timeout,
                    Callbacks.Create<ScanProgress>(ReportScanProgress));

                string total = FormatElapsed(stopwatch.Elapsed);
                StatusText = result.OpenPorts.Count == 0
                    ? $"No open ports on {target} ({range}, {total})."
                    : $"{PortCountTitle} on {target} ({range}, {total}).";

                // Not when the computer changed networks meanwhile: the result
                // could be from either. The router's MAC address may be known
                // only before or after; that is no change.
                HostPlace place = NetworkSnapshot.Read().PlaceOf(target);
                place = place with { Network = place.Network ?? network };
                if (!route.HasChanged && (network is null || network == place.Network))
                {
                    ScanHistoryService.Shared.Record(target, place, range, OpenPorts);
                }
            },
            elapsed => CurrentProgress is { } at
                ? $"Cancelled after {FormatElapsed(elapsed)} at {at.Text} of {range} — {PortCountTitle} found."
                : $"Cancelled after {FormatElapsed(elapsed)} — {PortCountTitle} found.");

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

    [RelayCommand]
    private async Task ExportCsvAsync()
    {
        if (VisiblePorts.Count == 0)
        {
            ShowNotice("Nothing to export yet — run a scan first.", InfoBarSeverity.Warning);
            return;
        }

        string host = ResultHost;
        string csv = Csv.Format(
            VisiblePorts.Select(p => new[]
            {
                host, p.Port.ToString(CultureInfo.InvariantCulture), p.Service ?? string.Empty,
                p.Iana ?? string.Empty, p.CategoryLabel, p.Description ?? string.Empty,
            }),
            new[] { "ip_address", "port", "service", "iana_service", "category", "description" });

        await SaveCsvAsync("ports", csv, $"{VisiblePorts.Count:N0} ports");
    }

    /// <summary>
    /// Loads a target IP, restoring any previously scanned open ports from history
    /// or resetting to an empty ready state if this IP has not been scanned yet.
    /// A running scan is left alone: looking at a result must not end it.
    /// </summary>
    public void LoadTargetIp(string ip, string? macAddress = null)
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

        latestRequest++;
        if (!IsEngineMissing)
        {
            HideNotice();
        }

        IpAddress = cleanIp;
        ClearPorts();
        ClearLog();

        HostPlace place = NetworkSnapshot.Read().PlaceOf(cleanIp);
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
        }

        NotifyEmptyStateChanged();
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

    /// <summary>The next scan was already agreed to, before it replaced another.</summary>
    private bool slowScanConfirmed;

    private static string RangeFromSettings =>
        AppSettings.GetString(AppSettings.DefaultPortRange, DefaultPortRange);

    /// <summary>
    /// Counts the hosts asked for, so that <see cref="ScanHostAsync"/> can
    /// tell whether it still is the latest after a wait.
    /// </summary>
    private int latestRequest;

    /// <summary>
    /// "Scan ports" on a device: scans it with the default ports. Replaces a
    /// running scan, as on macOS. Gives way to a later request for another host.
    /// </summary>
    public async Task ScanHostAsync(string ip, string? macAddress = null)
    {
        int request = ++latestRequest;
        if (string.IsNullOrWhiteSpace(IpAddress))
        {
            IpAddress = ip.Trim(); // LoadAsync restores the last host into an empty box
        }

        await LoadAsync();

        // Ask first: a scan that is stopped for this one cannot be resumed.
        bool replaces = request == latestRequest && ScanCommand.IsRunning;
        if (replaces && !await ConfirmSlowScanAsync(RangeFromSettings))
        {
            return;
        }

        while (request == latestRequest && ScanCommand.IsRunning)
        {
            CancelCommand.Execute(null);
            await ScanCommand.ExecutionTask!;
        }

        if (request != latestRequest)
        {
            return;
        }

        LoadTargetIp(ip, macAddress);
        FillRange(RangeFromSettings);
        if (ScanCommand.CanExecute(null))
        {
            slowScanConfirmed = replaces;
            await ScanCommand.ExecuteAsync(null);
        }
    }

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
