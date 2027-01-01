using System;
using System.Collections.Generic;
using System.Linq;

namespace NetScannerDesktop.Services;

/// <summary>What a device is recognised by from one scan to the next.</summary>
public interface IDevice
{
    string IpAddress { get; }
    string? MacAddress { get; }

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
    /// <param name="known">
    /// The devices of this range so far. Null when it was never scanned: then
    /// there is nothing to compare with, and nothing is new.
    /// </param>
    /// <param name="elsewhere">Devices known from scans of other ranges of the same network.</param>
    public static List<T> Apply<T>(
        IReadOnlyCollection<T>? known, IReadOnlyCollection<T> elsewhere, IReadOnlyCollection<IDevice> found, DateTime now)
        where T : IDevice
    {
        HashSet<string> shared = SharedMacs(found);
        shared.UnionWith(SharedMacs(known ?? []));

        foreach (IDevice device in found)
        {
            T? before = (known ?? []).Concat(elsewhere).FirstOrDefault(k => IsSame(k, device, shared));
            device.FirstSeen = before is not null ? before.FirstSeen : known is null ? null : now;
        }

        return (known ?? []).Where(k => !found.Any(device => IsSame(k, device, shared))).ToList();
    }

    /// <summary>
    /// The MAC address decides when both are known, as IP addresses change
    /// hands. One that several addresses have does not tell them apart: a
    /// Wi-Fi repeater can answer with its own for every device behind it.
    /// </summary>
    private static bool IsSame(IDevice a, IDevice b, HashSet<string> sharedMacs)
    {
        if (!string.IsNullOrEmpty(a.MacAddress) && !string.IsNullOrEmpty(b.MacAddress))
        {
            if (!a.MacAddress.Equals(b.MacAddress, StringComparison.OrdinalIgnoreCase))
            {
                return false;
            }

            if (!sharedMacs.Contains(a.MacAddress))
            {
                return true;
            }
        }

        return a.IpAddress == b.IpAddress;
    }

    private static HashSet<string> SharedMacs(IEnumerable<IDevice> devices) => devices
        .Where(d => !string.IsNullOrEmpty(d.MacAddress))
        .GroupBy(d => d.MacAddress!, StringComparer.OrdinalIgnoreCase)
        .Where(g => g.Count() > 1)
        .Select(g => g.Key)
        .ToHashSet(StringComparer.OrdinalIgnoreCase);

    private static HashSet<string> SharedMacs<T>(IReadOnlyCollection<T> devices) where T : IDevice =>
        SharedMacs(devices.Cast<IDevice>());
}
