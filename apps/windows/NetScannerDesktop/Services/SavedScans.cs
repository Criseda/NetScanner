using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using NetScannerDesktop.Models;

namespace NetScannerDesktop.Services;

/// <summary>The devices that the last finished scan of a subnet found.</summary>
public sealed class SavedScan
{
    /// <summary>The network it was on, see <see cref="HostPlace.Network"/>.</summary>
    public string Network { get; set; } = string.Empty;

    public string Subnet { get; set; } = string.Empty;
    public DateTime ScannedAt { get; set; }
    public List<SavedHost> Hosts { get; set; } = [];

    public static SavedScan From(string network, string subnet, DateTime scannedAt, IEnumerable<HostResult> hosts) => new()
    {
        Network = network,
        Subnet = subnet,
        ScannedAt = scannedAt,
        Hosts = hosts.Select(h => new SavedHost
        {
            IpAddress = h.IpAddress, Source = h.Source, FoundAt = h.FoundAt,
            Hostname = h.Hostname, MacAddress = h.MacAddress, Vendor = h.Vendor, Kind = h.Kind,
        }).ToList(),
    };

    public IEnumerable<HostResult> ToHosts() => Hosts.Select(h =>
    {
        var host = new HostResult(h.IpAddress, h.Source, h.FoundAt);
        host.ApplyDetail(new HostDetail(h.IpAddress, h.Hostname, h.MacAddress, h.Vendor, h.Kind));
        return host;
    });
}

public sealed class SavedHost
{
    public string IpAddress { get; set; } = string.Empty;
    public string Source { get; set; } = string.Empty;
    public DateTime FoundAt { get; set; }
    public string? Hostname { get; set; }
    public string? MacAddress { get; set; }
    public string? Vendor { get; set; }
    public string? Kind { get; set; }
}

/// <summary>
/// The last devices of each network, kept between launches. Like port
/// results (<see cref="ScanHistoryService"/>) they are only returned on the
/// network they were found on.
/// <para>
/// The file is read each time. It is needed once per launch and scan, and
/// the app can be open twice.
/// </para>
/// </summary>
public sealed class SavedScans
{
    private static readonly Lazy<SavedScans> LazyShared = new(() => new SavedScans(Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NetScanner", "devices.json")));

    /// <summary>The app's own file. The tests use theirs.</summary>
    public static SavedScans Shared => LazyShared.Value;

    private readonly string filePath;
    private readonly Func<DateTime> now;

    internal SavedScans(string filePath, Func<DateTime>? now = null)
    {
        this.filePath = filePath;
        this.now = now ?? (() => DateTime.Now);
    }

    /// <param name="network">Null when it cannot be recognised: then nothing is known to be from it.</param>
    public SavedScan? Get(string? network, string subnet) => network is null
        ? null
        : Load().FirstOrDefault(s => s.Network == network && s.Subnet == NetworkValidation.NormalizeCidr(subnet));

    /// <summary>Takes the place of the last one. A scan that found nothing leaves nothing to show.</summary>
    public void Record(string? network, string subnet, IEnumerable<HostResult> hosts)
    {
        if (network is null || NetworkValidation.NormalizeCidr(subnet) is not { } range)
        {
            return;
        }

        List<SavedScan> scans = Load();
        scans.RemoveAll(s => s.Network == network && s.Subnet == range);
        SavedScan scan = SavedScan.From(network, range, now(), hosts);
        if (scan.Hosts.Count > 0)
        {
            scans.Add(scan);
        }

        Save(scans);
    }

    public void Clear()
    {
        try
        {
            File.Delete(filePath);
        }
        catch
        {
            // In use by another program. Emptied is as good.
            Save([]);
        }
    }

    /// <summary>A missing or damaged file is an empty one. Old results are forgotten, as in <see cref="ScanHistoryService"/>.</summary>
    private List<SavedScan> Load()
    {
        try
        {
            if (!File.Exists(filePath))
            {
                return [];
            }

            List<SavedScan> all = JsonSerializer.Deserialize(
                File.ReadAllText(filePath), SavedScansJsonContext.Default.ListSavedScan) ?? [];
            List<SavedScan> usable = all.Where(IsUsable).ToList();

            // Forgotten means gone from the disk, too (see PRIVACY.md).
            if (usable.Count < all.Count)
            {
                Save(usable);
            }

            return usable;
        }
        catch
        {
            return [];
        }
    }

    private bool IsUsable(SavedScan? scan) =>
        scan is { Network: not null, Subnet: not null, Hosts: not null } &&
        now() - scan.ScannedAt <= ScanHistoryService.MaxAge &&
        scan.Hosts.All(h => h is { Source: not null } && NetworkValidation.NormalizeIpv4(h.IpAddress) is not null);

    private void Save(List<SavedScan> scans)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(filePath)!);
            File.WriteAllText(filePath + ".tmp", JsonSerializer.Serialize(scans, SavedScansJsonContext.Default.ListSavedScan));
            File.Move(filePath + ".tmp", filePath, overwrite: true);
        }
        catch
        {
            // Best effort: the results are still on screen.
        }
    }
}

[JsonSerializable(typeof(List<SavedScan>))]
internal sealed partial class SavedScansJsonContext : JsonSerializerContext
{
}
