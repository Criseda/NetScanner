using System;
using System.Collections.Generic;
using System.Diagnostics.CodeAnalysis;
using System.IO;
using System.Linq;
using System.Net.NetworkInformation;
using System.Text.Json;
using System.Text.Json.Serialization;
using NetScannerDesktop.Models;

namespace NetScannerDesktop.Services;

/// <summary>
/// Historical port scan entry for a specific host.
/// </summary>
public sealed class HostPortHistory
{
    public string IpAddress { get; set; } = string.Empty;

    /// <summary>Where it was scanned; null when that network cannot be recognised.</summary>
    public string? Network { get; set; }

    /// <summary>Which device had the address then, if known.</summary>
    public string? MacAddress { get; set; }

    /// <summary>The way to the host then. Only needed while the network is null, which is never saved.</summary>
    [JsonIgnore]
    public Route? Route { get; set; }

    public DateTime ScannedAt { get; set; } = DateTime.Now;
    public string PortRange { get; set; } = string.Empty;

    /// <summary>Open ports with the names the engine gave them, ascending.</summary>
    public List<PortResult> OpenPorts { get; set; } = new();
}

/// <summary>
/// Port results of earlier scans, kept between launches. An address is a
/// different device on every network, so a result belongs to the network it
/// was found on (<see cref="HostPlace.Network"/>) and is only
/// returned there.
/// </summary>
public sealed class ScanHistoryService
{
    /// <summary>Older results are forgotten: they say little about the device now.</summary>
    internal static readonly TimeSpan MaxAge = TimeSpan.FromDays(90);

    private static readonly Lazy<ScanHistoryService> LazyShared = new(CreateShared);

    /// <summary>
    /// The app's own history. Only opened when asked for: the tests use this
    /// class too, and must not touch the results of whoever runs them.
    /// </summary>
    public static ScanHistoryService Shared => LazyShared.Value;

    private readonly Dictionary<(string? Network, string Ip), HostPortHistory> history = new();
    private readonly object sync = new();
    private readonly string filePath;
    private readonly Func<DateTime> now;

    /// <summary>A result for this address was recorded.</summary>
    public event Action<string>? HistoryUpdated;
    public event Action? HistoryCleared;

    private int clearCount;

    /// <summary>
    /// How often the history was cleared. A scan keeps the number from its
    /// start, for <see cref="Record"/> to tell that it was cleared since.
    /// </summary>
    public int ClearCount
    {
        get
        {
            lock (sync)
            {
                return clearCount;
            }
        }
    }

    internal ScanHistoryService(string filePath, Func<DateTime>? now = null)
    {
        this.filePath = filePath;
        this.now = now ?? (() => DateTime.Now);
        LoadFromDisk();
    }

    private static ScanHistoryService CreateShared()
    {
        var shared = new ScanHistoryService(Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "NetScanner", "history.json"));
        NetworkChange.NetworkAddressChanged += (_, _) => shared.ForgetUnrecognised(Route.To);
        return shared;
    }

    /// <summary>
    /// Keeps the result of a scan. On a network that cannot be recognised it is
    /// not saved, and only lasts while the way to the host stays the same.
    /// </summary>
    /// <param name="startedAt">
    /// <see cref="ClearCount"/> at the start of the scan. Nothing is kept when
    /// the history was cleared since: the user wants nothing left of what was
    /// done before.
    /// </param>
    /// <returns>Whether the result was kept.</returns>
    public bool Record(string ip, HostPlace place, string portRange, IEnumerable<PortResult> openPorts, int? startedAt = null)
    {
        if (NetworkValidation.NormalizeIpv4(ip) is not { } cleanIp)
        {
            return false;
        }

        lock (sync)
        {
            if (startedAt is not null && startedAt != clearCount)
            {
                return false;
            }

            history.Remove((null, cleanIp));
            history[(place.Network, cleanIp)] = new HostPortHistory
            {
                IpAddress = cleanIp,
                Network = place.Network,
                MacAddress = place.Mac,
                Route = place.Route,
                ScannedAt = now(),
                PortRange = portRange,
                OpenPorts = openPorts.OrderBy(p => p.Port).ToList()
            };
            SaveToDisk();
        }

        HistoryUpdated?.Invoke(cleanIp);
        return true;
    }

    /// <summary>
    /// The result for this address at this place, unless another device has
    /// the address now. An unknown MAC address, then or now, proves nothing.
    /// </summary>
    public bool TryGet(string ip, HostPlace place, [NotNullWhen(true)] out HostPortHistory? entry)
    {
        entry = null;
        if (NetworkValidation.NormalizeIpv4(ip) is not { } cleanIp)
        {
            return false;
        }

        lock (sync)
        {
            // One without a network is the newer one (see Record). It also
            // counts once the network has been recognised after all.
            bool isFound = history.TryGetValue((null, cleanIp), out HostPortHistory? found) &&
                place.Route is not null && found.Route == place.Route;
            if (!isFound && place.Network is not null)
            {
                isFound = history.TryGetValue((place.Network, cleanIp), out found);
            }

            if (isFound && !IsExpired(found!) && !AreDifferent(found!.MacAddress, place.Mac))
            {
                entry = found;
            }
        }

        return entry is not null;
    }

    public void Clear()
    {
        lock (sync)
        {
            clearCount++;
            history.Clear();
            DeleteDiskFile();
        }

        HistoryCleared?.Invoke();
    }

    /// <summary>
    /// After a network change: an unrecognised network reached in another way
    /// may be another one. Other changes, such as WSL starting, do not matter.
    /// </summary>
    internal void ForgetUnrecognised(Func<string, Route?> routeTo)
    {
        lock (sync)
        {
            foreach (var (key, entry) in history.Where(h => h.Key.Network is null).ToList())
            {
                if (routeTo(key.Ip) != entry.Route)
                {
                    history.Remove(key);
                }
            }
        }
    }

    private bool IsExpired(HostPortHistory entry) => now() - entry.ScannedAt > MaxAge;

    internal static bool AreDifferent(string? macThen, string? macNow) =>
        !string.IsNullOrEmpty(macThen) && !string.IsNullOrEmpty(macNow) &&
        !string.Equals(macThen, macNow, StringComparison.OrdinalIgnoreCase);

    private void LoadFromDisk()
    {
        try
        {
            if (!File.Exists(filePath))
            {
                return;
            }

            bool isOutdated = false;
            string json = File.ReadAllText(filePath);
            foreach (HostPortHistory item in JsonSerializer.Deserialize(json, HistoryJsonContext.Default.ListHostPortHistory) ?? [])
            {
                // Up to 2.0.1 a result did not say its network. It could be from any.
                if (!string.IsNullOrWhiteSpace(item.IpAddress) && !string.IsNullOrEmpty(item.Network) && !IsExpired(item))
                {
                    history[(item.Network, item.IpAddress)] = item;
                }
                else
                {
                    isOutdated = true;
                }
            }

            // Forgotten means gone from the disk, too (see PRIVACY.md).
            if (isOutdated)
            {
                SaveToDisk();
            }
        }
        catch
        {
            // Best effort; never crash startup for corrupted history.
        }
    }

    private void SaveToDisk()
    {
        try
        {
            string? dir = Path.GetDirectoryName(filePath);
            if (!string.IsNullOrEmpty(dir))
            {
                Directory.CreateDirectory(dir);
            }

            List<HostPortHistory> kept = history.Values.Where(h => h.Network is not null && !IsExpired(h)).ToList();
            string json = JsonSerializer.Serialize(kept, HistoryJsonContext.Default.ListHostPortHistory);
            File.WriteAllText(filePath + ".tmp", json);
            File.Move(filePath + ".tmp", filePath, overwrite: true);
        }
        catch
        {
            // Disk persistence is best-effort.
        }
    }

    private void DeleteDiskFile()
    {
        try
        {
            File.Delete(filePath);
        }
        catch
        {
        }
    }
}

/// <summary>
/// Source-generated serializer for history.json: no runtime reflection,
/// so it keeps working in trimmed Release builds. Computed (get-only)
/// properties such as <see cref="PortResult.CategoryLabel"/> stay out of
/// the file.
/// </summary>
[JsonSourceGenerationOptions(IgnoreReadOnlyProperties = true)]
[JsonSerializable(typeof(List<HostPortHistory>))]
internal sealed partial class HistoryJsonContext : JsonSerializerContext
{
}
