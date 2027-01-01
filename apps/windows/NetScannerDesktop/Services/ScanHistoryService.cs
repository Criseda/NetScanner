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

    public DateTime ScannedAt { get; set; } = DateTime.Now;
    public string PortRange { get; set; } = string.Empty;

    /// <summary>Open ports with the names the engine gave them, ascending.</summary>
    public List<PortResult> OpenPorts { get; set; } = new();
}

/// <summary>
/// Port results of earlier scans, kept between launches. An address is a
/// different device on every network, so a result belongs to the network it
/// was found on (<see cref="NetworkSnapshot.NetworkOf"/>) and is only
/// returned there.
/// </summary>
public sealed class ScanHistoryService
{
    /// <summary>Older results are forgotten: they say little about the device now.</summary>
    internal static readonly TimeSpan MaxAge = TimeSpan.FromDays(90);

    public static ScanHistoryService Shared { get; } = CreateShared();

    private readonly Dictionary<(string? Network, string Ip), HostPortHistory> history = new();
    private readonly object sync = new();
    private readonly string filePath;
    private readonly Func<DateTime> now;

    /// <summary>A result for this address was recorded.</summary>
    public event Action<string>? HistoryUpdated;
    public event Action? HistoryCleared;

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
        NetworkChange.NetworkAddressChanged += (_, _) => shared.ForgetUnrecognised();
        return shared;
    }

    /// <param name="network">
    /// Where the host was scanned, or null when that cannot be recognised. Such
    /// a result is not saved, and only lasts until the computer's networks change.
    /// </param>
    /// <param name="mac">The host's MAC address, if known.</param>
    public void Record(string ip, string? network, string? mac, string portRange, IEnumerable<PortResult> openPorts)
    {
        if (string.IsNullOrWhiteSpace(ip))
        {
            return;
        }

        string cleanIp = ip.Trim();
        lock (sync)
        {
            history[(network, cleanIp)] = new HostPortHistory
            {
                IpAddress = cleanIp,
                Network = network,
                MacAddress = mac,
                ScannedAt = now(),
                PortRange = portRange,
                OpenPorts = openPorts.OrderBy(p => p.Port).ToList()
            };
            SaveToDisk();
        }

        HistoryUpdated?.Invoke(cleanIp);
    }

    /// <summary>
    /// The result for this address on this network, unless another device has
    /// the address now. An unknown MAC address, then or now, proves nothing.
    /// </summary>
    public bool TryGet(string ip, string? network, string? mac, [NotNullWhen(true)] out HostPortHistory? entry)
    {
        lock (sync)
        {
            if (history.TryGetValue((network, (ip ?? string.Empty).Trim()), out entry) &&
                !IsExpired(entry) && !AreDifferent(entry.MacAddress, mac))
            {
                return true;
            }
        }

        entry = null;
        return false;
    }

    public void Clear()
    {
        lock (sync)
        {
            history.Clear();
            DeleteDiskFile();
        }

        HistoryCleared?.Invoke();
    }

    /// <summary>After a network change, an unrecognised network may be another one.</summary>
    internal void ForgetUnrecognised()
    {
        lock (sync)
        {
            foreach (var key in history.Keys.Where(k => k.Network is null).ToList())
            {
                history.Remove(key);
            }
        }
    }

    private bool IsExpired(HostPortHistory entry) => now() - entry.ScannedAt > MaxAge;

    private static bool AreDifferent(string? macThen, string? macNow) =>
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

            string json = File.ReadAllText(filePath);
            foreach (HostPortHistory item in JsonSerializer.Deserialize(json, HistoryJsonContext.Default.ListHostPortHistory) ?? [])
            {
                // Up to 2.0.1 a result did not say its network. It could be from any.
                if (!string.IsNullOrWhiteSpace(item.IpAddress) && !string.IsNullOrEmpty(item.Network) && !IsExpired(item))
                {
                    history[(item.Network, item.IpAddress)] = item;
                }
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
