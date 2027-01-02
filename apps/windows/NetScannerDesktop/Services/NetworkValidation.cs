using System;
using System.Linq;

namespace NetScannerDesktop.Services;

/// <summary>
/// Input checks for the scan forms. Every method returns false plus a
/// message the UI can show directly, so no exception handling in the view.
/// </summary>
public static class NetworkValidation
{
    /// <summary>
    /// Strict dotted quad, the only form the engine accepts. IPAddress.TryParse
    /// alone is too lenient: it takes legacy shorthand ("192.168.1" means
    /// 192.168.0.1) and hex/octal octets, which ns rejects after the form
    /// already said they were fine.
    /// </summary>
    public static bool IsValidIpv4(string? text)
    {
        string[] octets = (text ?? string.Empty).Trim().Split('.');
        return octets.Length == 4 && octets.All(o =>
            o.Length is >= 1 and <= 3 && o.All(char.IsAsciiDigit) && int.Parse(o) <= 255);
    }

    /// <summary>
    /// The usual way to write an address, or null when it is not valid. The
    /// engine reads 192.168.1.010 as 192.168.1.10, while IPAddress.Parse takes
    /// a leading zero for octal and makes it 192.168.1.8.
    /// </summary>
    public static string? NormalizeIpv4(string? text) =>
        IsValidIpv4(text) ? string.Join('.', text!.Trim().Split('.').Select(int.Parse)) : null;

    public static bool TryParseCidr(string? text, out string error)
    {
        error = string.Empty;

        if (string.IsNullOrWhiteSpace(text))
        {
            error = "Enter a subnet like 192.168.1.0/24.";
            return false;
        }

        string[] parts = text.Trim().Split('/');
        if (parts.Length != 2 || !IsValidIpv4(parts[0]))
        {
            error = "Use CIDR notation, e.g. 192.168.1.0/24.";
            return false;
        }

        if (!int.TryParse(parts[1], out int prefix) || prefix < 0 || prefix > 32)
        {
            error = "Prefix length must be between /0 and /32.";
            return false;
        }

        return true;
    }

    public static int PrefixLength(string cidr) =>
        int.Parse(cidr.Trim().Split('/')[1]);

    /// <summary>
    /// How many host addresses ns will probe. Mirrors the engine's
    /// usableHosts: network and broadcast are skipped, except for
    /// /31 and /32 which have no such addresses.
    /// </summary>
    public static long CountUsableHosts(string cidr)
    {
        int prefix = PrefixLength(cidr);
        if (prefix >= 31)
        {
            return 1L << (32 - prefix);
        }

        return (1L << (32 - prefix)) - 2;
    }

    /// <summary>"192.168.1.0/24" for "192.168.1.7/24"; null for what is no subnet.</summary>
    public static string? NormalizeCidr(string? cidr) => Network(cidr) is var (address, prefix)
        ? $"{ToText(address)}/{prefix}" : null;

    /// <summary>The first address that a scan of the subnet probes.</summary>
    public static string? FirstHost(string? cidr) => Network(cidr) is var (address, prefix)
        ? ToText(prefix >= 31 ? address : address + 1) : null;

    /// <summary>Whether an address is in the subnet.</summary>
    public static bool Contains(string cidr, string ip) => Network(cidr) is var (address, prefix) &&
        Network($"{ip}/{prefix}") is var (ofIp, _) && ofIp == address;

    private static (uint Address, int Prefix)? Network(string? cidr)
    {
        if (string.IsNullOrWhiteSpace(cidr) || !TryParseCidr(cidr, out _))
        {
            return null;
        }

        string text = cidr.Trim();
        int prefix = PrefixLength(text);
        uint address = System.Buffers.Binary.BinaryPrimitives.ReadUInt32BigEndian(
            System.Net.IPAddress.Parse(NormalizeIpv4(text.Split('/')[0])!).GetAddressBytes());
        return (prefix == 0 ? 0 : address & (uint.MaxValue << (32 - prefix)), prefix);
    }

    private static string ToText(uint address) => string.Join('.', address >> 24, (address >> 16) & 255, (address >> 8) & 255, address & 255);

    /// <summary>A scan of more hosts than this has to be confirmed.</summary>
    public const long LargeScanHosts = 4096;

    /// <summary>Reads "1-1024", or "80" for a single port.</summary>
    public static bool TryParsePortRange(string? text, out int start, out int end, out string error)
    {
        start = 0;
        end = 0;
        error = string.Empty;

        if (string.IsNullOrWhiteSpace(text))
        {
            error = "Enter a port or a range, like 80 or 1-1024.";
            return false;
        }

        string[] parts = text.Trim().Split('-');
        if (parts.Length > 2 ||
            !int.TryParse(parts[0].Trim(), out start) ||
            !int.TryParse(parts[^1].Trim(), out end))
        {
            error = "Use a port or a range, like 80 or 1-1024.";
            return false;
        }

        if (start < 1 || start > 65535 || end < 1 || end > 65535)
        {
            error = "Ports must be between 1 and 65535.";
            return false;
        }

        // The engine accepts either order; normalise the same way.
        if (start > end)
        {
            (start, end) = (end, start);
        }

        return true;
    }

    /// <summary>As people write it: "1-1024", or "80" for a single port.</summary>
    public static string FormatPortRange(int start, int end) => start == end ? $"{start}" : $"{start}-{end}";

    /// <summary>
    /// Parses the optional per-probe timeout for <c>ns -p ... --timeout</c>.
    /// Empty means "engine default (500ms)". Otherwise 1-60000ms.
    /// </summary>
    public static bool TryParseTimeout(string? text, out int? timeoutMs, out string error)
    {
        timeoutMs = null;
        error = string.Empty;

        if (string.IsNullOrWhiteSpace(text))
        {
            return true;
        }

        if (!int.TryParse(text.Trim(), out int value))
        {
            error = "Timeout must be a number of milliseconds, e.g. 500.";
            return false;
        }

        if (value < 1 || value > 60000)
        {
            error = "Timeout must be between 1 and 60000 ms.";
            return false;
        }

        timeoutMs = value;
        return true;
    }
}
