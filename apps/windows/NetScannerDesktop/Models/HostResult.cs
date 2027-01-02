using System;
using System.Collections.Generic;
using System.Linq;
using CommunityToolkit.Mvvm.ComponentModel;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.Models;

/// <summary>
/// One live host found by <c>ns -s</c>.
/// <see cref="Source"/> says how it was first seen: TCP probe, mDNS or SSDP
/// reply, ARP harvest (the host was quiet on TCP) or ICMP ping. Hostname, MAC and vendor arrive
/// later, after the sweep, when device identification is on. Also tracks
/// the open ports if this host has been port scanned.
/// </summary>
public sealed partial class HostResult : ObservableObject, IDevice
{
    public string IpAddress { get; }

    // These two change when a new scan finds a saved device again.
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(AllDetailsText))]
    private string source;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(FoundAtShort), nameof(FoundAtText), nameof(AllDetailsText))]
    private DateTime foundAt;

    /// <summary>For the table: the time, or the day when that was not today.</summary>
    public string FoundAtShort => FoundAt.ToString(IsFromToday ? "T" : "d");

    public string FoundAtText => FoundAt.ToString(IsFromToday ? "T" : "g");

    /// <summary>A device from an earlier launch can be days old.</summary>
    private bool IsFromToday => FoundAt.Date == DateTime.Today;

    /// <summary>
    /// What is known of the device is from an earlier launch. Another one can
    /// have the address by now, also when it answers.
    /// </summary>
    public bool IsSaved { get; set; }

    /// <summary>The MAC address that the address has now, as far as the scan on screen says.</summary>
    public string? CurrentMacAddress => IsSaved ? null : MacAddress;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsNew), nameof(StatusText), nameof(AllDetailsText))]
    private DateTime? firstSeen;

    public string? EarlierMacAddress { get; set; }

    public bool IsNew => !IsMissing && FirstSeen is { } seen && DateTime.Now - seen < DeviceChanges.NewFor;

    /// <summary>Known from an earlier scan. The last one did not see it, which does not say that it is gone.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsNew), nameof(RowOpacity), nameof(StatusText), nameof(AllDetailsText))]
    private bool isMissing;

    public double RowOpacity => IsMissing ? 0.6 : 1;

    public string? StatusText => IsMissing ? "Not seen in this scan" : IsNew ? "New" : null;

    /// <summary>For scripts, in the exported file.</summary>
    private string StatusId => IsMissing ? "not_seen" : IsNew ? "new" : string.Empty;

    /// <summary>
    /// Where the host was when it was found. Once the computer is on another
    /// network, the same address is another device.
    /// </summary>
    public HostPlace? FoundIn { get; set; }

    /// <summary>False once this computer has left the network the host was found on.</summary>
    public bool IsOn(NetworkSnapshot networks) =>
        FoundIn is not { } foundIn || foundIn.IsSameNetworkAs(networks.PlaceOf(IpAddress));

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(DetailsLine), nameof(DisplayName), nameof(PortsButtonLabel), nameof(HasHostname), nameof(HasNoHostname), nameof(DetailsTitle), nameof(AllDetailsText))]
    private string? hostname;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(DetailsLine), nameof(HasMacAddress), nameof(AllDetailsText))]
    private string? macAddress;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(NameWithoutHostname), nameof(DetailsLine), nameof(HasVendor), nameof(DetailsTitle), nameof(AllDetailsText))]
    private string? vendor;

    /// <summary>The engine's id for the kind of device; null when it cannot tell.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(KindGlyph), nameof(KindLabel), nameof(NameWithoutHostname), nameof(ShowKindIcon), nameof(ShowUnknownIcon), nameof(KnownKind), nameof(DetailsTitle), nameof(AllDetailsText))]
    private string? kind;

    /// <summary>One of this computer's own addresses. Those can change between two scans.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(KindGlyph), nameof(KindLabel), nameof(NameWithoutHostname), nameof(ShowKindIcon), nameof(ShowUnknownIcon), nameof(KnownKind), nameof(DetailsTitle), nameof(AllDetailsText))]
    private bool isThisPc;

    public bool IsKindKnown => IsThisPc || !string.IsNullOrEmpty(Kind);

    // One icon is shown of three, as each has its own theme color.
    public bool ShowKindIcon => IsKindKnown && !IsThisPc;
    public bool ShowUnknownIcon => !IsKindKnown;

    public string KindGlyph => IsThisPc ? DeviceKind.ThisPcGlyph : DeviceKind.GlyphFor(Kind);

    public string KindLabel => IsThisPc ? DeviceKind.ThisPcLabel : DeviceKind.LabelFor(Kind);

    public string? KnownKind => IsKindKnown ? KindLabel : null;

    // Enable the matching "Copy" menu entries only when there is something to copy.
    public bool HasHostname => !string.IsNullOrEmpty(Hostname);

    public bool HasNoHostname => !HasHostname;

    /// <summary>
    /// Nothing says what it is: no hostname and no kind. The manufacturer
    /// does not: one from Apple can be a phone, a computer or a TV.
    /// </summary>
    public bool IsUnidentified => HasNoHostname && !IsKindKnown;

    /// <summary>Shown in the Name column instead of a missing hostname.</summary>
    public string NameWithoutHostname => DeviceName.WithoutHostname(Vendor, KindLabel);

    /// <summary>The heading of the details, the same as in the Name column.</summary>
    public string DetailsTitle => HasHostname ? Hostname! : NameWithoutHostname;

    public bool HasMacAddress => !string.IsNullOrEmpty(MacAddress);
    public bool HasVendor => !string.IsNullOrEmpty(Vendor);

    /// <summary>Hostname when known, else the IP: what a person calls this device.</summary>
    public string DisplayName => Hostname ?? IpAddress;

    /// <summary>"nas-storage · Synology Incorporated · 00:11:32:…", for the filter.</summary>
    public string DetailsLine => string.Join(" · ",
        new[] { Hostname, Vendor, MacAddress }.Where(s => !string.IsNullOrEmpty(s)));

    /// <summary>Open ports from the last port scan of this host; null when never scanned.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(HasWebPages), nameof(MayHaveWebPage), nameof(HasBrowserEntry), nameof(HasScannedPorts), nameof(PortsNote), nameof(HasOpenPorts), nameof(PortsSummary), nameof(PortsCellText), nameof(PortsDetail), nameof(OpenPortCount), nameof(PortsButtonText), nameof(PortsButtonLabel), nameof(AllDetailsText))]
    private IReadOnlyList<PortResult>? openPorts;

    public bool HasScannedPorts => OpenPorts is not null;

    /// <summary>A scan that was started on the Discovery page is running.</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(PortsCellText), nameof(PortsButtonText), nameof(PortsButtonLabel))]
    private bool isScanningPorts;

    public string PortsCellText => IsScanningPorts ? "Scanning…" : PortsSummary;

    public bool HasOpenPorts => OpenPorts is { Count: > 0 };

    /// <summary>The addresses of the web pages that a port scan found.</summary>
    public IEnumerable<string> WebPages =>
        OpenPorts is null ? [] : OpenPorts.Where(p => p.IsWebPort).OrderBy(p => p.Port).Select(p => p.WebAddress(IpAddress));

    public bool HasWebPages => WebPages.Any();

    /// <summary>The ports that the last port scan covered, such as "1-1024".</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(MayHaveWebPage), nameof(HasBrowserEntry), nameof(PortsNote))]
    private string? scannedRange;

    /// <summary>No web page is known, but no port scan has looked at port 80 either.</summary>
    public bool MayHaveWebPage => !HasWebPages &&
        !(HasScannedPorts && NetworkValidation.TryParsePortRange(ScannedRange, out int start, out int end, out _)
            && start <= 80 && end >= 80);

    public bool HasBrowserEntry => HasWebPages || MayHaveWebPage;

    /// <summary>What the list of ports in the details says about itself.</summary>
    public string PortsNote => OpenPorts is null ? "Not scanned yet."
        : string.IsNullOrEmpty(ScannedRange) ? (HasOpenPorts ? string.Empty : "None found.")
        : HasOpenPorts ? $"Scanned: {ScannedRange}"
        : $"None found. Scanned: {ScannedRange}";

    /// <summary>Table cell: "22 SSH, 80 HTTP, +2 more", "None open", or empty before a port scan.</summary>
    public string PortsSummary => OpenPorts is null ? string.Empty : PortResult.Summarize(OpenPorts);

    /// <summary>Every open port, for the tooltip, the filter and export.</summary>
    public string PortsDetail => OpenPorts is null ? string.Empty : PortResult.ListAll(OpenPorts);

    /// <summary>Sort key for the ports column: -1 before a port scan, so unscanned hosts sort last.</summary>
    public int OpenPortCount => OpenPorts?.Count ?? -1;

    public string PortsButtonText => HasScannedPorts || IsScanningPorts ? "View ports" : "Scan ports";

    /// <summary>The button for a screen reader, which reads it without its row.</summary>
    public string PortsButtonLabel => $"{PortsButtonText} of {DisplayName}";

    /// <summary>
    /// "Copy > All details": one labelled line per known field, in table
    /// column order, so it pastes readably into a note or a message.
    /// </summary>
    public string AllDetailsText => string.Join(Environment.NewLine, new[]
    {
        Line("Name", Hostname),
        Line("Kind", IsKindKnown ? KindLabel : null),
        Line("IP address", IpAddress),
        Line("Manufacturer", Vendor),
        Line("MAC address", MacAddress),
        Line("Found via", Source),
        Line("Open ports", PortsSummaryForTable),
        Line("Found at", FoundAtText),
        Line("Status", StatusText),
    }.Where(line => line is not null));

    private static string? Line(string label, string? value) =>
        string.IsNullOrEmpty(value) ? null : $"{label}: {value}";

    /// <summary>
    /// "Copy > Everything (as a table)", under the headings of the table.
    /// </summary>
    public static string FormatTable(IEnumerable<HostResult> hosts) => TextTable.Format(
        ["Name", "IP address", "Manufacturer", "MAC address", "Found via", "Open ports", "Found at", "Kind", "Status"],
        hosts.Select(h => new[]
        {
            h.Hostname ?? string.Empty, h.IpAddress, h.Vendor ?? string.Empty, h.MacAddress ?? string.Empty,
            h.Source, h.PortsSummaryForTable, h.FoundAtText, h.IsKindKnown ? h.KindLabel : string.Empty, h.StatusText ?? string.Empty,
        }));

    /// <summary>
    /// For Export. Scripts read these columns, and the macOS app is to write
    /// the same (<c>protocol/export/hosts.csv</c>): only add new ones, at the end.
    /// </summary>
    public static string FormatCsv(IEnumerable<HostResult> hosts) => Csv.Format(
        hosts.Select(h => new[]
        {
            h.IpAddress, h.Hostname ?? string.Empty, h.MacAddress ?? string.Empty, h.Vendor ?? string.Empty,
            h.Source, h.FoundAt.ToString("s"), h.PortsDetail, h.Kind ?? string.Empty, h.StatusId,
        }),
        ["ip_address", "hostname", "mac_address", "vendor", "source", "found_at", "ports", "kind", "status"]);

    private string PortsSummaryForTable => OpenPorts is null ? string.Empty : OpenPorts.Count > 0 ? PortsDetail : "None open";

    /// <summary>
    /// The row for screen readers: a ListView names a row after its item.
    /// Everything in the row, what matters most first.
    /// </summary>
    public override string ToString() => string.Join(", ", new[]
    {
        Hostname,
        StatusText?.ToLowerInvariant(),
        IsKindKnown ? KindLabel : null,
        IpAddress,
        Vendor,
        IsScanningPorts ? "scanning its ports" : OpenPorts is null ? null : HasOpenPorts ? $"open ports: {PortsSummary}" : "no open ports",
        $"found via {Source} at {FoundAtText}",
        HasMacAddress ? $"MAC address {MacAddress}" : null,
    }.Where(part => !string.IsNullOrEmpty(part)));

    public HostResult(string ipAddress, string source, DateTime foundAt)
    {
        IpAddress = ipAddress;
        this.source = source;
        this.foundAt = foundAt;
    }

    /// <summary>A new scan got an answer from the address. Who it is comes later.</summary>
    public void FoundAgain(HostResult found)
    {
        Source = found.Source;
        FoundAt = found.FoundAt;
    }

    public void ApplyDetail(HostDetail detail)
    {
        IsSaved = false;
        Hostname = detail.Hostname;
        MacAddress = detail.MacAddress;
        Vendor = detail.Vendor;
        Kind = detail.Kind;
    }

    /// <summary>Everything searchable about the host, for the filter box.</summary>
    public bool Matches(string filter) =>
        IpAddress.Contains(filter, StringComparison.OrdinalIgnoreCase) ||
        Source.Contains(filter, StringComparison.OrdinalIgnoreCase) ||
        (IsThisPc && DeviceKind.ThisPcLabel.Contains(filter, StringComparison.OrdinalIgnoreCase)) ||
        (!string.IsNullOrEmpty(Kind) && DeviceKind.LabelFor(Kind).Contains(filter, StringComparison.OrdinalIgnoreCase)) ||
        DetailsLine.Contains(filter, StringComparison.OrdinalIgnoreCase) ||
        (HasNoHostname && NameWithoutHostname.Contains(filter, StringComparison.OrdinalIgnoreCase)) ||
        (StatusText?.Contains(filter, StringComparison.OrdinalIgnoreCase) ?? false) ||
        PortsDetail.Contains(filter, StringComparison.OrdinalIgnoreCase);
}
