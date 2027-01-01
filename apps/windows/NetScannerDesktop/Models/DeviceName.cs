using System;
using System.Collections.Generic;
using System.Linq;

namespace NetScannerDesktop.Models;

/// <summary>
/// What to call a device that has no hostname: "Espressif device", after its
/// manufacturer. Only for showing. It is not a name the device has, so it is
/// never copied, exported or sorted by.
/// </summary>
public static class DeviceName
{
    /// <summary>
    /// Forms of company, which only make a name longer: "Sagemcom Broadband
    /// SAS". Without dots and slashes, as in "Co." and "A/S".
    /// </summary>
    private static readonly HashSet<string> CompanyForms = new(StringComparer.OrdinalIgnoreCase)
    {
        "Inc", "Incorporated", "Incorporation", "Corp", "Corporation", "Co", "Company", "LLC", "LP",
        "Ltd", "Limited", "Private", "Pvt", "Pte", "Pty", "PLC",
        "GmbH", "AG", "KG", "BV", "NV", "SA", "SAS", "SARL", "SRL", "SpA", "AB", "AS", "ApS", "Oy", "Oyj", "KK",
    };

    public static string WithoutHostname(string? vendor)
    {
        // "Private" is what the register says when the manufacturer is not disclosed.
        if (string.IsNullOrWhiteSpace(vendor) || vendor.Trim().Equals("Private", StringComparison.OrdinalIgnoreCase))
        {
            return DeviceKind.Unknown;
        }

        string name = ShortVendor(vendor);
        return name.EndsWith(" device", StringComparison.OrdinalIgnoreCase) ? name : $"{name} device";
    }

    /// <summary>"Salcomp (Shenzhen) CO., LTD." as "Salcomp".</summary>
    private static string ShortVendor(string vendor)
    {
        int end = vendor.IndexOfAny([',', '(']);
        List<string> words = [.. (end > 0 ? vendor[..end] : vendor).Split(' ', StringSplitOptions.RemoveEmptyEntries)];
        while (words.Count > 1 &&
            (words[^1] is "&" or "-" || CompanyForms.Contains(string.Concat(words[^1].Where(char.IsLetter)))))
        {
            words.RemoveAt(words.Count - 1);
        }

        return string.Join(' ', words);
    }
}
