using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Globalization;
using System.Threading.Tasks;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.ViewModels;

/// <summary>
/// A port scan of a device on the Discovery page, shown in its details. Apart
/// from the Port scan page, whose host and results it leaves alone. It uses the
/// ports and the timeout from Settings, and goes on while another device is
/// selected.
/// </summary>
public sealed partial class DevicePortScanViewModel : ScanViewModelBase
{
    private static readonly IComparer<PortResult> ByPort =
        Comparer<PortResult>.Create((a, b) => a.Port.CompareTo(b.Port));

    private readonly FilteredSortedView<PortResult> portView = new(ByPort);

    /// <summary>The device of the running scan, or of the last one if its result was not kept.</summary>
    private HostResult? target;

    private Task? running;
    private int latestRequest;

    /// <summary>The running scan was given up, and so is what it found.</summary>
    private bool isForgotten;

    /// <summary>The device has answered nothing, and is on no network of this PC.</summary>
    private bool isOffNetwork;

    public DevicePortScanViewModel() : base(new NetScannerService(), defaultSortColumn: "port")
    {
        ScanHistoryService.Shared.HistoryCleared += () =>
        {
            if (!IsScanning)
            {
                SetTarget(null);
            }
        };

        // A newer result, from the Port scan page.
        ScanHistoryService.Shared.HistoryUpdated += ip =>
        {
            if (!IsScanning && target?.IpAddress == ip)
            {
                SetTarget(null);
            }
        };
    }

    /// <summary>Set by the page: whether the list has a saved result for the device of this scan.</summary>
    public Func<bool>? IsResultListed { get; set; }

    /// <summary>
    /// Set by the page: whether this computer is still on the network of the
    /// device. If not, another device can have its address. Says so to the user.
    /// </summary>
    public Func<HostResult, Task<bool>>? CanReach { get; set; }

    /// <summary>The open ports found so far.</summary>
    public ObservableCollection<PortResult> Ports => portView.View;

    /// <summary>A scan started or ended, or its result went.</summary>
    public event Action? Changed;

    /// <summary>
    /// Whether there is more to show of the device than its saved result: a
    /// running scan, or one that was cancelled or failed. A discovery scan
    /// makes new rows, so it goes by what is known of the device.
    /// </summary>
    public bool IsFor(HostResult? host) => target is not null && host is not null &&
        (host == target ||
            (host.IpAddress == target.IpAddress &&
            !ScanHistoryService.AreDifferent(host.MacAddress, target.MacAddress) &&
            !(host.FoundIn is { } there && target.FoundIn is { } here && !there.IsSameNetworkAs(here))));

    public bool IsScanningFor(HostResult? host) => IsScanning && IsFor(host);

    /// <summary>Whether the device of the scan is still on the network it was found on. True without one.</summary>
    public bool IsReachedOn(NetworkSnapshot networks) => target?.IsOn(networks) != false;

    /// <summary>Ends the scan, and drops what it found.</summary>
    public void Forget()
    {
        isForgotten = true;
        CancelCommand.Execute(null);
        SetTarget(null);
    }

    private void SetTarget(HostResult? host)
    {
        target = host;
        Changed?.Invoke();
    }

    /// <summary>
    /// Scans a device. Takes the place of a scan that is running, as on the
    /// Port scan page, and gives way to a later request.
    /// </summary>
    public async Task ScanAsync(HostResult host)
    {
        int request = ++latestRequest;
        if (IsScanningFor(host) || !await CanReachAsync(host) || request != latestRequest)
        {
            return;
        }

        string range = AppSettings.GetString(AppSettings.DefaultPortRange, PortScanViewModel.DefaultPortRange);
        if (!NetworkValidation.TryParsePortRange(range, out int start, out int end, out _))
        {
            NetworkValidation.TryParsePortRange(PortScanViewModel.DefaultPortRange, out start, out end, out _);
        }

        int? timeout = int.TryParse(AppSettings.GetString(AppSettings.DefaultTimeout),
            NumberStyles.Integer, CultureInfo.InvariantCulture, out int t) ? t : null;

        // Ask first: a scan that is stopped for this one cannot be resumed.
        if (ScanEstimate.SlowPortScanWarning(end - start + 1, timeout) is { } warning &&
            ConfirmLargeScanAsync is not null && !await ConfirmLargeScanAsync(warning))
        {
            return;
        }

        while (request == latestRequest && IsScanning)
        {
            CancelCommand.Execute(null);
            await running!;
        }

        // The question and the end of the other scan take time.
        if (request == latestRequest && await CanReachAsync(host) && request == latestRequest)
        {
            running = RunAsync(host, start, end, timeout);
            await running;
        }
    }

    private async Task<bool> CanReachAsync(HostResult host) => CanReach is null || await CanReach(host);

    private async Task RunAsync(HostResult host, int start, int end, int? timeout)
    {
        string ip = host.IpAddress;
        string range = NetworkValidation.FormatPortRange(start, end);
        AppSettings.PushRecent(AppSettings.PortRecent, ip);
        target = host;
        isForgotten = false;
        isOffNetwork = false;
        bool isKept = false;

        int clearCount = ScanHistoryService.Shared.ClearCount;
        var portProgress = Callbacks.Create<PortResult>(port =>
        {
            portView.Add(port);
            RefreshProgress();
        });

        var offNetwork = Callbacks.Create<bool>(isOff =>
        {
            isOffNetwork = isOff;
            RefreshProgress();
        });

        ScanOutcome outcome = await RunScanAsync(
            portView.Clear,
            _ => CurrentProgress is null ? $"Scanning {range}…" : $"{ProgressStatusPart(withRemaining: true)} • {FoundText}",
            async (token, stopwatch) =>
            {
                using PlaceWatch place = await PlaceWatch.StartAsync(ip);
                await Scanner.ScanPortsAsync(
                    ip, start, end, portProgress, Callbacks.Create<string>(AppendLogLine), token, timeout,
                    Callbacks.Create<ScanProgress>(ReportScanProgress), offNetwork);

                string total = FormatElapsed(stopwatch.Elapsed);
                HostPlace? stayed = await place.StayedAsync();
                StatusText = isOffNetwork ? OffNetworkText : $"{FoundText} on {ip} ({range}, {total}).";

                // Silence from out of reach says nothing about the device's ports.
                if (stayed is { } at && !isOffNetwork)
                {
                    isKept = ScanHistoryService.Shared.Record(ip, at, range, portView.Source, clearCount);
                }
            },
            _ => CurrentProgress is { } at ? $"Stopped at {at.Text} of {range}. {FoundText}." : $"Stopped. {FoundText}.");

        if (outcome == ScanOutcome.Failed)
        {
            SetStatusQuietly($"Scan failed: {NoticeText}"); // That it failed was just said.
        }

        // Kept with the device, which shows it from here on. Not if the address
        // is another device's by now, or on another network.
        SetTarget(isForgotten || (isKept && IsResultListed?.Invoke() != false) ? null : host);
    }

    private const string OffNetworkText = "No answer. This PC is not on the network of this device, which may be out of reach.";

    private string FoundText => portView.Source.Count switch
    {
        0 when isOffNetwork => "No answer so far. This PC is not on the network of this device",
        0 => "No open ports",
        1 => "1 open port",
        int n => $"{n:N0} open ports",
    };

    protected override void OnScanStateChanged() => Changed?.Invoke();

    // Always by port.
    protected override void ApplySort()
    {
    }

    protected override string ColumnName(string column) => column;
}
