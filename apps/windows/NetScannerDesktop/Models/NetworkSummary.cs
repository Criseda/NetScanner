using System;
using System.Collections.Generic;
using System.Linq;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.Models;

/// <summary>
/// The scan whose devices are listed, as far as the summary needs it.
/// <paramref name="Place"/> is where the range was when it was scanned.
/// </summary>
public sealed record ListedScan(string Subnet, HostPlace Place)
{
    /// <summary>Null while it runs.</summary>
    public DateTime? EndedAt { get; init; }

    /// <summary>False for a scan that was stopped or failed: it does not say how many devices there are.</summary>
    public bool IsComplete { get; init; }

    /// <summary>Whether its devices were compared with an earlier scan. Without that, none is known to be new.</summary>
    public bool IsCompared { get; init; }

    /// <summary>Whether it looked up what every device is. Without that, "unidentified" says nothing.</summary>
    public bool IsIdentified { get; init; }

    public static ListedScan From(SavedScan saved, HostPlace place) => new(saved.Subnet, place)
    {
        EndedAt = saved.ScannedAt, IsComplete = true, IsCompared = saved.IsCompared, IsIdentified = saved.IsIdentified,
    };

    /// <summary>
    /// While a new scan brings the list up to date, and for good when that
    /// ends early: the devices it added are neither compared nor identified.
    /// </summary>
    public ListedScan Updating() => this with { IsCompared = false, IsIdentified = false };

    /// <summary>The marks of new devices went with the history.</summary>
    public ListedScan WithoutHistory() => this with { IsCompared = false };

    /// <param name="place">
    /// Where the range is now; null when the computer moved during the scan.
    /// The scan may have been the first to reach the router, by which the
    /// network is recognised.
    /// </param>
    /// <param name="identified">Whether the scan was asked to identify devices. It does so last, so one that ended early did not.</param>
    public ListedScan Ended(DateTime at, HostPlace? place, bool isComplete, bool isCompared, bool identified) => this with
    {
        Place = Place.Network is null && place is { } known ? known : Place,
        EndedAt = at,
        IsComplete = isComplete,
        IsCompared = isCompared,
        IsIdentified = isComplete && identified,
    };
}

/// <summary>
/// What the details pane says of the network while no device is selected:
/// figures of the scan, and facts that stay the same. What is not known is
/// null, and not shown.
/// </summary>
public sealed record NetworkSummary(string Range)
{
    public string? Devices { get; init; }
    public string? New { get; init; }
    public string? Unidentified { get; init; }
    public string? LastScan { get; init; }

    /// <summary>What Windows calls the adapter, as in the list of subnets.</summary>
    public string? Network { get; init; }

    public string? ThisPc { get; init; }
    public string? Router { get; init; }

    /// <param name="subnet">What the next scan is going to look at. The listed scan goes first: the figures are its.</param>
    /// <param name="hosts">The devices that the listed scan found.</param>
    /// <returns>Null without a valid subnet.</returns>
    public static NetworkSummary? Of(
        string? subnet, ListedScan? scan, IReadOnlyCollection<HostResult> hosts, NetworkSnapshot networks, DateTime now)
    {
        // One that ended early without a device says nothing, so the next scan is what counts.
        if (scan is { EndedAt: not null, IsComplete: false } && hosts.Count == 0)
        {
            scan = null;
        }

        if (NetworkValidation.NormalizeCidr(scan?.Subnet ?? subnet) is not { } range)
        {
            return null;
        }

        // After a move, this computer's address and router are those of another network.
        bool isStillThere = scan is null ||
            scan.Place.IsSameNetworkAs(networks.PlaceOf(NetworkValidation.FirstHost(range)!));
        return Of(range, scan, hosts, isStillThere ? networks.AttachmentOf(range) : null, now);
    }

    internal static NetworkSummary Of(
        string range, ListedScan? scan, IReadOnlyCollection<HostResult> hosts, Attachment? on, DateTime now)
    {
        var summary = new NetworkSummary(range)
        {
            Network = on?.Subnet.AdapterName,
            ThisPc = on?.Address,
            Router = on?.Router,
        };

        if (scan is null)
        {
            return summary;
        }

        return summary with
        {
            Devices = $"{hosts.Count:N0}",
            New = scan.IsCompared ? $"{hosts.Count(h => h.IsNew):N0}" : null,
            Unidentified = scan.IsIdentified ? $"{hosts.Count(h => h.IsUnidentified):N0}" : null,
            LastScan = scan.EndedAt is { } ended ? Capitalized(Age.Text(now - ended)) : null,
        };
    }

    private static string Capitalized(string text) => char.ToUpperInvariant(text[0]) + text[1..];
}
