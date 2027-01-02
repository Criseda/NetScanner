using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Runtime.InteropServices;

namespace NetScannerDesktop.Services;

/// <summary>
/// One IPv4 network attached to this machine, shown as a suggestion so
/// users rarely have to type a subnet by hand.
/// </summary>
/// <param name="Cidr">The network itself, for example 192.168.1.0/24.</param>
/// <param name="AdapterName">What Windows calls the adapter, for example "Wi-Fi".</param>
/// <param name="IsPrimary">Whether this adapter carries the default route.</param>
/// <param name="IsVirtual">Whether the adapter is software, as those of Hyper-V, WSL and VMware.</param>
public sealed record LocalSubnet(string Cidr, string AdapterName, bool IsPrimary = false, bool IsVirtual = false);

/// <summary>
/// One of this computer's addresses, with the adapter and router it uses
/// there, and how good that adapter's default route is, if it has one.
/// </summary>
internal sealed record Attachment(
    LocalSubnet Subnet, uint AdapterIndex, string Address, string? Router, uint? DefaultRouteMetric);

/// <summary>
/// One entry in the subnet box dropdown: a local network (labelled with its
/// adapter) or a recent scan (labelled "Recent").
/// </summary>
public sealed record SubnetSuggestion(string Cidr, string Label)
{
    // AutoSuggestBox shows ToString() in the text box after a pick.
    public override string ToString() => Cidr;
}

/// <summary>
/// Finds the machine's own subnets via the OS network interfaces.
/// Used to suggest scan targets and to pre-fill the discovery form.
/// </summary>
public static class LocalNetwork
{
    /// <summary>
    /// The attached IPv4 networks worth scanning, the likeliest first (see
    /// <see cref="InOrder"/>). Skips loopback, link-local and VPN tunnels,
    /// which have no neighbors to discover.
    /// </summary>
    public static List<LocalSubnet> GetLocalSubnets() =>
        SubnetsOf(Attachments(NetworkInterface.GetAllNetworkInterfaces()));

    internal static List<LocalSubnet> SubnetsOf(IEnumerable<Attachment> attachments) =>
        InOrder(MarkPrimary(attachments.Select(a => (a.Subnet, a.DefaultRouteMetric)).ToList()));

    /// <summary>
    /// Every IPv4 address of this computer, also those on networks that are
    /// not offered for scanning, such as a VPN's. An adapter that is down does
    /// not count: another device can have its address by now.
    /// </summary>
    internal static HashSet<string> OwnAddresses(IEnumerable<NetworkInterface> adapters)
    {
        var found = new HashSet<string>();
        foreach (NetworkInterface adapter in adapters)
        {
            if (adapter.OperationalStatus != OperationalStatus.Up)
            {
                continue;
            }

            try
            {
                found.UnionWith(adapter.GetIPProperties().UnicastAddresses
                    .Where(a => a.Address.AddressFamily == AddressFamily.InterNetwork)
                    .Select(a => a.Address.ToString()));
            }
            catch (NetworkInformationException)
            {
                // It went away while being read.
            }
        }

        return found;
    }

    /// <summary>
    /// The same networks as this computer is connected to them, in no order.
    /// One reached by cable and by Wi-Fi is there twice.
    /// </summary>
    internal static List<Attachment> Attachments(IEnumerable<NetworkInterface> adapters)
    {
        var found = new List<Attachment>();
        Dictionary<uint, uint> defaultRoutes = DefaultRouteMetrics();

        foreach (NetworkInterface adapter in adapters)
        {
            if (adapter.OperationalStatus != OperationalStatus.Up ||
                adapter.NetworkInterfaceType is NetworkInterfaceType.Loopback
                    or NetworkInterfaceType.Tunnel or NetworkInterfaceType.Ppp or VirtualTunnel)
            {
                continue;
            }

            try
            {
                IPInterfaceProperties properties = adapter.GetIPProperties();
                uint index = (uint)properties.GetIPv4Properties().Index;
                (bool isVirtual, bool isPointToPoint) = AdapterKind(index);
                if (isPointToPoint)
                {
                    continue;
                }

                foreach (UnicastIPAddressInformation address in properties.UnicastAddresses)
                {
                    // Link-local (169.254.x.x) is rarely worth scanning.
                    if (address.Address.AddressFamily != AddressFamily.InterNetwork ||
                        IPAddress.IsLoopback(address.Address) ||
                        address.Address.GetAddressBytes() is [169, 254, ..])
                    {
                        continue;
                    }

                    // Some VPNs look like Ethernet, but have no room for a neighbor.
                    int prefix = CountMaskBits(address.IPv4Mask);
                    if (prefix >= 31)
                    {
                        continue;
                    }

                    string cidr = $"{NetworkAddress(address.Address, address.IPv4Mask)}/{prefix}";
                    found.Add(new Attachment(
                        new LocalSubnet(cidr, adapter.Name, IsVirtual: isVirtual),
                        index, address.Address.ToString(), RouterOn(cidr, properties),
                        defaultRoutes.TryGetValue(index, out uint metric) ? metric : null));
                }
            }
            catch (NetworkInformationException)
            {
                // No IPv4 on this adapter, or it went away while being read.
            }
        }

        return found;
    }

    /// <summary>
    /// Marks the network with the best default route, which is the one with
    /// the lowest metric. A virtual adapter only counts when no real one has a
    /// default route: it can be Hyper-V's external switch, which takes over
    /// from the real adapter, but also a VPN that looks like Ethernet and takes
    /// all traffic.
    /// </summary>
    internal static IEnumerable<LocalSubnet> MarkPrimary(IReadOnlyCollection<(LocalSubnet Subnet, uint? Metric)> networks)
    {
        bool isVirtual = !networks.Any(n => n.Metric is not null && !n.Subnet.IsVirtual);
        uint? best = networks.Where(n => n.Subnet.IsVirtual == isVirtual).Min(n => n.Metric);
        return networks.Select(n => n.Subnet with
        {
            IsPrimary = best is not null && n.Metric == best && n.Subnet.IsVirtual == isVirtual,
        });
    }

    /// <summary>With several routers, always the same one: a network is recognised by it.</summary>
    private static string? RouterOn(string cidr, IPInterfaceProperties properties) => properties.GatewayAddresses
        .Where(g => g.Address.AddressFamily == AddressFamily.InterNetwork)
        .Select(g => g.Address.ToString())
        .Where(ip => Contains(cidr, ip))
        .MinBy(ip => NetworkKey($"{ip}/32"));

    /// <summary>
    /// The connection to a range, which is the one of the adapter that leads
    /// there. Null when that is another one, such as a VPN that took over a
    /// part of the network. While <paramref name="adapter"/> is not known, a
    /// range is on a network that it is inside of, but a larger range is on
    /// none: a virtual network can happen to lie in one behind the router.
    /// </summary>
    internal static Attachment? On(string cidr, IEnumerable<Attachment> attachments, uint? adapter) => attachments
        .Where(a => NetworkValidation.NormalizeCidr(cidr) is { } range &&
            (adapter is null
                ? IsInside(range, a.Subnet.Cidr)
                : a.AdapterIndex == adapter && (IsInside(range, a.Subnet.Cidr) || IsInside(a.Subnet.Cidr, range))))
        .OrderBy(a => a.Subnet.IsVirtual)
        .FirstOrDefault();

    private static bool IsInside(string cidr, string larger) =>
        NetworkValidation.PrefixLength(cidr) >= NetworkValidation.PrefixLength(larger) && Contains(larger, cidr.Split('/')[0]);

    internal static bool Contains(string cidr, string ip) =>
        NetworkKey($"{ip}/{NetworkValidation.PrefixLength(cidr)}") == NetworkKey(cidr);

    /// <summary>
    /// The network with the default route first, other real ones next, and
    /// those of virtual adapters (Hyper-V, WSL, VMware) last. A network
    /// reached through two adapters is listed once, under the better one.
    /// </summary>
    internal static List<LocalSubnet> InOrder(IEnumerable<LocalSubnet> networks) => networks
        .OrderBy(s => s.IsPrimary ? 0 : s.IsVirtual ? 2 : 1)
        .ThenBy(s => s.AdapterName, StringComparer.OrdinalIgnoreCase)
        .ThenBy(s => NetworkKey(s.Cidr))
        .DistinctBy(s => s.Cidr)
        .ToList();

    /// <summary>
    /// The subnet to offer for the next scan. That of the last session, if the
    /// user typed it. If it was one of this computer's own networks, only while
    /// the computer is on it: after that, the same scan would find nothing.
    /// Otherwise the likeliest network, or <paramref name="current"/> while
    /// the computer is on none.
    /// </summary>
    internal static string SubnetToOffer(string saved, bool wasAttached, IReadOnlyList<LocalSubnet> networks, string current = "")
    {
        if (!string.IsNullOrWhiteSpace(saved) && (!wasAttached || IsAttached(saved, networks)))
        {
            return saved;
        }

        return networks.Count > 0 ? networks[0].Cidr : current.Length > 0 ? current : saved;
    }

    /// <summary>
    /// Whether <paramref name="cidr"/> is exactly one of these networks, also
    /// when written with a host's address (192.168.1.20/24).
    /// </summary>
    internal static bool IsAttached(string cidr, IEnumerable<LocalSubnet> networks) =>
        NetworkValidation.TryParseCidr(cidr, out _) && networks.Any(s => NetworkKey(s.Cidr) == NetworkKey(cidr));

    /// <summary>
    /// Whether the app may scan a subnet again without being asked: only one
    /// that this computer is on now, and none that the user would have to
    /// confirm. That it was scanned before is up to the caller.
    /// </summary>
    internal static bool MayRescan(string cidr, IEnumerable<LocalSubnet> networks) =>
        IsAttached(cidr, networks) && NetworkValidation.CountUsableHosts(cidr.Trim()) <= NetworkValidation.LargeScanHosts;

    /// <summary>Network address and prefix length, for comparing and sorting.</summary>
    private static (uint Network, int Prefix) NetworkKey(string cidr)
    {
        int prefix = NetworkValidation.PrefixLength(cidr);
        uint address = 0;
        foreach (string octet in cidr.Trim().Split('/')[0].Split('.'))
        {
            address = (address << 8) | uint.Parse(octet);
        }

        return (prefix == 0 ? 0 : address & (uint.MaxValue << (32 - prefix)), prefix);
    }

    private static int CountMaskBits(IPAddress? mask)
    {
        if (mask is null)
        {
            return 24;
        }

        int bits = 0;
        foreach (byte octet in mask.GetAddressBytes())
        {
            bits += System.Numerics.BitOperations.PopCount(octet);
        }

        return bits;
    }

    private static string NetworkAddress(IPAddress address, IPAddress? mask)
    {
        if (mask is null)
        {
            return address.ToString();
        }

        byte[] ip = address.GetAddressBytes();
        byte[] maskBytes = mask.GetAddressBytes();
        byte[] network = new byte[ip.Length];

        for (int i = 0; i < ip.Length; i++)
        {
            network[i] = (byte)(ip[i] & maskBytes[i]);
        }

        return new IPAddress(network).ToString();
    }

    // What .NET does not tell ------------------------------------------------

    /// <summary>IF_TYPE_PROP_VIRTUAL, which WireGuard and other VPNs use. .NET has no name for it.</summary>
    private const NetworkInterfaceType VirtualTunnel = (NetworkInterfaceType)53;

    /// <summary>
    /// The adapters with a default route, and its metric. Several can have
    /// one: Wi-Fi next to a cable, or a VPN. Windows uses the lowest metric.
    /// </summary>
    private static Dictionary<uint, uint> DefaultRouteMetrics()
    {
        uint size = 0;
        GetIpForwardTable(null, ref size, false);
        byte[] table = new byte[size + 10 * RouteSize]; // room for routes added in between
        size = (uint)table.Length;
        var metrics = new Dictionary<uint, uint>();
        if (GetIpForwardTable(table, ref size, false) != 0)
        {
            return metrics;
        }

        uint count = BitConverter.ToUInt32(table, 0);
        for (int i = 0; i < count; i++)
        {
            // MIB_IPFORWARDROW: destination, mask, ..., adapter at 16, metric
            // (the route's and the adapter's together) at 36.
            int row = 4 + i * RouteSize;
            if (BitConverter.ToUInt64(table, row) != 0)
            {
                continue; // not a default route
            }

            uint adapter = BitConverter.ToUInt32(table, row + 16);
            uint metric = BitConverter.ToUInt32(table, row + 36);
            metrics[adapter] = metrics.TryGetValue(adapter, out uint other) ? Math.Min(metric, other) : metric;
        }

        return metrics;
    }

    /// <summary>An adapter that cannot be read counts as an ordinary one.</summary>
    private static (bool IsVirtual, bool IsPointToPoint) AdapterKind(uint index)
    {
        var row = new AdapterRow { Index = index };
        return GetIfEntry2(ref row) == 0
            ? ((row.Flags & 1) == 0, row.AccessType == PointToPoint)
            : (false, false);
    }

    private const int RouteSize = 56;

    /// <summary>NET_IF_ACCESS_POINT_TO_POINT</summary>
    private const int PointToPoint = 3;

    /// <summary>The parts of MIB_IF_ROW2 used here.</summary>
    [StructLayout(LayoutKind.Explicit, Size = 1352)]
    private struct AdapterRow
    {
        [FieldOffset(8)] public uint Index;
        [FieldOffset(1144)] public int AccessType;
        [FieldOffset(1152)] public byte Flags; // bit 0: HardwareInterface
    }

    [DllImport("iphlpapi.dll")]
    private static extern uint GetIfEntry2(ref AdapterRow row);

    [DllImport("iphlpapi.dll")]
    private static extern uint GetIpForwardTable(byte[]? table, ref uint size, bool order);
}
