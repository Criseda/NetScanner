using System;
using System.Collections.Generic;
using System.Linq;

namespace NetScannerDesktop.Services;

/// <summary>What a device is recognised by from one scan to the next.</summary>
public interface IDevice
{
    string IpAddress { get; }
    string? MacAddress { get; }

    /// <summary>
    /// The one it had when it was last identified, for a device whose MAC
    /// address the last scan did not get. Without it, one scan with "Identify
    /// devices" off would make every device a stranger to the next.
    /// </summary>
    string? EarlierMacAddress { get; set; }

    /// <summary>When it first showed up on its network; null for one that was there from the first scan on.</summary>
    DateTime? FirstSeen { get; set; }
}

/// <summary>
/// Compares a finished scan with what was known of the network. The macOS app
/// is to follow the same rules, and <c>protocol/device-changes.json</c> has
/// examples for both.
/// </summary>
public static class DeviceChanges
{
    /// <summary>
    /// How long a device counts as new. Not just until the next scan: one
    /// starts whenever the app opens, and the mark would be gone unseen.
    /// </summary>
    public static readonly TimeSpan NewFor = TimeSpan.FromDays(1);

    /// <summary>
    /// Sets <see cref="IDevice.FirstSeen"/> of what was found, and returns the
    /// known devices of the range that were not.
    /// </summary>
    /// <param name="known">The devices of this range so far, those that the last scan saw first.</param>
    /// <param name="elsewhere">Devices known from scans of other ranges of the same network.</param>
    /// <param name="wasLookedAt">
    /// Whether an earlier scan would have found a device at this address. If
    /// not, one that was never seen there says nothing.
    /// </param>
    public static List<T> Apply<T>(
        IReadOnlyCollection<T> known, IReadOnlyCollection<T> elsewhere, IReadOnlyCollection<IDevice> found,
        Func<string, bool> wasLookedAt, DateTime now)
        where T : class, IDevice
    {
        HashSet<string> shared = SharedMacs(found);
        shared.UnionWith(SharedMacs(known));
        Dictionary<IDevice, T> here = Match(known, found, shared);
        Dictionary<IDevice, T> there = Match(elsewhere, found.Where(d => !here.ContainsKey(d)).ToList(), shared);

        foreach (IDevice device in found)
        {
            T? before = here.GetValueOrDefault(device) ?? there.GetValueOrDefault(device);
            device.EarlierMacAddress = string.IsNullOrEmpty(device.MacAddress) && before is not null ? MacOf(before) : null;
            device.FirstSeen = before is not null ? before.FirstSeen : wasLookedAt(device.IpAddress) ? now : null;
        }

        return Missing(known, found, here);
    }

    /// <summary>The known devices that are not among the found ones.</summary>
    public static List<T> Missing<T>(IReadOnlyCollection<T> known, IReadOnlyCollection<IDevice> found) where T : class, IDevice
    {
        HashSet<string> shared = SharedMacs(found);
        shared.UnionWith(SharedMacs(known));
        return Missing(known, found, Match(known, found, shared));
    }

    private static List<T> Missing<T>(
        IReadOnlyCollection<T> known, IReadOnlyCollection<IDevice> found, Dictionary<IDevice, T> matches) where T : class, IDevice
    {
        // Nothing but its address is known of some. If that answered, it is not missing.
        HashSet<string> answered = found.Select(d => d.IpAddress).ToHashSet();
        HashSet<T> seen = matches.Values.ToHashSet();
        return known.Where(k => !seen.Contains(k) && !(MacOf(k) is null && answered.Contains(k.IpAddress))).ToList();
    }

    /// <summary>
    /// Finds the known device that each found one is. The MAC address decides
    /// when both are known, as IP addresses change hands. One that several
    /// addresses have does not tell them apart: a Wi-Fi repeater can answer
    /// with its own for every device behind it. A found device is one known
    /// one at most, or another that had its address would be lost.
    /// </summary>
    private static Dictionary<IDevice, T> Match<T>(
        IReadOnlyCollection<T> known, IReadOnlyCollection<IDevice> found, HashSet<string> sharedMacs) where T : class, IDevice
    {
        var matches = new Dictionary<IDevice, T>();
        var byMac = new Dictionary<string, T>(StringComparer.OrdinalIgnoreCase);
        foreach (T k in known)
        {
            if (MacOf(k) is { } mac && !sharedMacs.Contains(mac))
            {
                byMac.TryAdd(mac, k);
            }
        }

        foreach (IDevice device in found)
        {
            if (!string.IsNullOrEmpty(device.MacAddress) && byMac.TryGetValue(device.MacAddress, out T? k))
            {
                matches[device] = k;
            }
        }

        HashSet<T> taken = matches.Values.ToHashSet();
        ILookup<string, T> byIp = known.Where(k => !taken.Contains(k)).ToLookup(k => k.IpAddress);
        foreach (IDevice device in found.Where(d => !matches.ContainsKey(d)))
        {
            if (byIp[device.IpAddress].FirstOrDefault(k =>
                !taken.Contains(k) && !ScanHistoryService.AreDifferent(MacOf(k), device.MacAddress)) is { } same)
            {
                matches[device] = same;
                taken.Add(same);
            }
        }

        return matches;
    }

    private static string? MacOf(IDevice device) =>
        !string.IsNullOrEmpty(device.MacAddress) ? device.MacAddress
        : !string.IsNullOrEmpty(device.EarlierMacAddress) ? device.EarlierMacAddress : null;

    private static HashSet<string> SharedMacs(IEnumerable<IDevice> devices) => devices
        .Where(d => !string.IsNullOrEmpty(d.MacAddress))
        .GroupBy(d => d.MacAddress!, StringComparer.OrdinalIgnoreCase)
        .Where(g => g.Count() > 1)
        .Select(g => g.Key)
        .ToHashSet(StringComparer.OrdinalIgnoreCase);
}
