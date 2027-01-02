using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Threading;
using NetScannerDesktop.Models;

namespace NetScannerDesktop.Services;

/// <summary>The devices of a subnet: what the last finished scan found, and what earlier ones did.</summary>
public sealed class SavedScan
{
    /// <summary>The network it was on, see <see cref="HostPlace.Network"/>.</summary>
    public string Network { get; set; } = string.Empty;

    public string Subnet { get; set; } = string.Empty;
    public DateTime ScannedAt { get; set; }

    /// <summary>
    /// All scans of it so far used ping, which misses what the usual method
    /// finds. Those devices are no news when that is used for the first time.
    /// </summary>
    public bool IsPingOnly { get; set; }

    /// <summary>Whether an earlier scan had looked at the whole range, to tell what is new. False in older files, which do not say.</summary>
    public bool IsCompared { get; set; }

    /// <summary>Whether the last scan identified its devices. False in older files, which do not say.</summary>
    public bool IsIdentified { get; set; }

    public List<SavedHost> Hosts { get; set; } = [];

    public static SavedScan From(string network, string subnet, DateTime scannedAt, IEnumerable<HostResult> hosts, IEnumerable<SavedHost> missing) => new()
    {
        Network = network,
        Subnet = subnet,
        ScannedAt = scannedAt,
        Hosts = hosts.Select(h => new SavedHost
        {
            IpAddress = h.IpAddress, Source = h.Source, FoundAt = h.FoundAt,
            Hostname = h.Hostname, MacAddress = h.MacAddress, Vendor = h.Vendor, Kind = h.Kind,
            FirstSeen = h.FirstSeen, EarlierMacAddress = h.EarlierMacAddress,
        }).Concat(missing).ToList(),
    };

    public IEnumerable<HostResult> ToHosts() => Hosts.Select(h => h.ToHost());

    /// <summary>
    /// After a scan that did not finish: which of the rows that are listed as
    /// not seen still are, next to what it found. None is added: a scan that
    /// was stopped before can have found it.
    /// </summary>
    public List<HostResult> StillMissing(IEnumerable<HostResult> listed, IReadOnlyCollection<HostResult> found)
    {
        List<SavedHost> missing = DeviceChanges.Missing(Hosts, found).Where(h => h.IsMissing).ToList();
        return listed.Where(row => missing.Any(h => h.IpAddress == row.IpAddress && h.MacAddress == row.MacAddress)).ToList();
    }
}

public sealed class SavedHost : IDevice
{
    public string IpAddress { get; set; } = string.Empty;
    public string Source { get; set; } = string.Empty;
    public DateTime FoundAt { get; set; }
    public string? Hostname { get; set; }
    public string? MacAddress { get; set; }
    public string? Vendor { get; set; }
    public string? Kind { get; set; }
    public DateTime? FirstSeen { get; set; }
    public string? EarlierMacAddress { get; set; }

    /// <summary>The last scan did not see it. <see cref="FoundAt"/> is when one last did.</summary>
    public bool IsMissing { get; set; }

    public HostResult ToHost()
    {
        var host = new HostResult(IpAddress, Source, FoundAt);
        host.ApplyDetail(new HostDetail(IpAddress, Hostname, MacAddress, Vendor, Kind));
        host.IsSaved = true;
        host.FirstSeen = FirstSeen;
        host.IsMissing = IsMissing;
        return host;
    }
}

/// <summary>What a scan says next to the earlier ones.</summary>
/// <param name="Missing">Devices that are known, and were not seen.</param>
/// <param name="IsCompared">Whether an earlier scan had looked at the whole range. If not, that no device is new says nothing.</param>
public sealed record RecordedScan(IReadOnlyList<HostResult> Missing, bool IsCompared)
{
    public static RecordedScan Nothing { get; } = new([], false);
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
        : Load()?.FirstOrDefault(s => s.Network == network && s.Subnet == NetworkValidation.NormalizeCidr(subnet));

    /// <summary>
    /// Takes the place of the last scan of this range. What that one knew and
    /// this one did not see is kept, and returned. Devices that are new to the
    /// network get their <see cref="HostResult.FirstSeen"/>.
    /// </summary>
    public RecordedScan Record(
        string? network, string subnet, IReadOnlyCollection<HostResult> hosts, bool usedPing = false, bool identified = false)
    {
        if (network is null || NetworkValidation.NormalizeCidr(subnet) is not { } range)
        {
            return RecordedScan.Nothing;
        }

        // The scans of other networks must not go because this could not be read.
        if (Load() is not { } scans)
        {
            return RecordedScan.Nothing;
        }

        List<SavedScan> ofNetwork = scans.Where(s => s.Network == network).ToList();
        SavedScan? last = ofNetwork.FirstOrDefault(s => s.Subnet == range);
        List<SavedScan> comparable = ofNetwork.Where(s => usedPing || !s.IsPingOnly).ToList();
        bool isCompared = comparable.Any(s =>
            NetworkValidation.Contains(s.Subnet, range.Split('/')[0]) &&
            NetworkValidation.PrefixLength(s.Subnet) <= NetworkValidation.PrefixLength(range));
        List<SavedHost> missing = DeviceChanges.Apply(
            last?.Hosts ?? [],
            ofNetwork.Where(s => s != last).SelectMany(s => s.Hosts).ToList(),
            hosts,
            ip => comparable.Any(s => NetworkValidation.Contains(s.Subnet, ip)),
            now());
        missing.ForEach(h => h.IsMissing = true);

        scans.RemoveAll(s => s == last);
        SavedScan scan = SavedScan.From(network, range, now(), hosts, missing);
        scan.IsPingOnly = usedPing && last?.IsPingOnly != false;
        scan.IsCompared = isCompared;
        scan.IsIdentified = identified;
        if (scan.Hosts.Count > 0)
        {
            scans.Add(scan);
        }

        Save(scans);
        return new RecordedScan(missing.Select(h => h.ToHost()).ToList(), isCompared);
    }

    /// <summary>False when the results are still on the disk.</summary>
    public bool Clear()
    {
        try
        {
            File.Delete(filePath + ".tmp");
            try
            {
                File.Delete(filePath);
            }
            catch (IOException)
            {
                // Another program is reading it. Often it can still be emptied.
                File.WriteAllText(filePath, "[]");
            }

            return true;
        }
        catch (DirectoryNotFoundException)
        {
            return true;
        }
        catch
        {
            return false;
        }
    }

    /// <summary>Old results go from the disk whichever network the computer is on (see PRIVACY.md).</summary>
    public void ForgetOld() => Load();

    /// <summary>
    /// A missing or damaged file is an empty one. Null when it cannot be read
    /// now, as another program has it open. Old results are forgotten, as in
    /// <see cref="ScanHistoryService"/>.
    /// </summary>
    private List<SavedScan>? Load()
    {
        try
        {
            if (!File.Exists(filePath))
            {
                return [];
            }

            List<SavedScan> all = JsonSerializer.Deserialize(
                ReadText(), SavedScansJsonContext.Default.ListSavedScan) ?? [];
            List<SavedScan> usable = all.Where(IsUsable).ToList();

            // A device that stays away is forgotten as well.
            int forgotten = usable.Sum(s => s.Hosts.RemoveAll(h => now() - h.FoundAt > ScanHistoryService.MaxAge));
            usable.RemoveAll(s => s.Hosts.Count == 0);
            if (usable.Count < all.Count || forgotten > 0)
            {
                Save(usable);
            }

            return usable;
        }
        catch (JsonException)
        {
            return [];
        }
        catch
        {
            return null;
        }
    }

    /// <summary>Tries again for a moment: a virus scanner or another window soon lets go.</summary>
    private string ReadText()
    {
        for (int attempt = 1; ; attempt++)
        {
            try
            {
                return File.ReadAllText(filePath);
            }
            catch (IOException) when (attempt < 4)
            {
                Thread.Sleep(50);
            }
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
