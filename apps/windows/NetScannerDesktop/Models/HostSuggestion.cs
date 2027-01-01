using System;
using System.Collections.Generic;
using System.Linq;

namespace NetScannerDesktop.Models;

/// <summary>
/// One entry in the host box dropdown: a device that Discovery found
/// (labelled with its name) or a host scanned before (labelled "Recent").
/// </summary>
public sealed record HostSuggestion(string IpAddress, string Label)
{
    /// <summary>What a screen reader says. The box itself takes the address.</summary>
    public override string ToString() => $"{IpAddress}, {Label}";

    /// <summary>
    /// The devices found, by address, and then the recent hosts that are not
    /// among them. An empty filter lists everything.
    /// </summary>
    public static IEnumerable<HostSuggestion> For(
        IEnumerable<HostResult> found, IEnumerable<string> recent, string filter)
    {
        string f = filter.Trim();
        return found
            // A version number has four parts that sort as numbers, like an address.
            .OrderBy(h => Version.TryParse(h.IpAddress, out Version? order) ? order : null)
            .Select(h => new HostSuggestion(h.IpAddress, h.HasHostname ? h.Hostname! : h.NameWithoutHostname))
            .Concat(recent.Select(ip => new HostSuggestion(ip, "Recent")))
            .DistinctBy(s => s.IpAddress)
            .Where(s => s.IpAddress.Contains(f, StringComparison.OrdinalIgnoreCase) ||
                        s.Label.Contains(f, StringComparison.OrdinalIgnoreCase));
    }
}
