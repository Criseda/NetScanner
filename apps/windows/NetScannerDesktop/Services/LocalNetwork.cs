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

/// <summary>One of this computer's addresses, with the adapter and router it uses there.</summary>
internal sealed record Attachment(LocalSubnet Subnet, uint AdapterIndex, string Address, string? Router);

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
    public static List<LocalSubnet> GetLocalSubnets() => InOrder(Attachments().Select(a => a.Subnet));

    /// <summary>
    /// The same networks as this computer is connected to them, in no order.
    /// One reached by cable and by Wi-Fi is there twice.
    /// </summary>
    internal static List<Attachment> Attachments()
    {
        var found = new List<Attachment>();
        uint? defaultRoute = DefaultRouteInterface();

        foreach (NetworkInterface adapter in NetworkInterface.GetAllNetworkInterfaces())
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
                        new LocalSubnet(cidr, adapter.Name, index == defaultRoute, isVirtual),
                        index, address.Address.ToString(), RouterOn(cidr, properties)));
                }
            }
            catch (NetworkInformationException)
            {
                // No IPv4 on this adapter, or it went away while being read.
            }
        }

        return found;
    }

    /// <summary>With several routers, always the same one: a network is recognised by it.</summary>
    private static string? RouterOn(string cidr, IPInterfaceProperties properties) => properties.GatewayAddresses
        .Where(g => g.Address.AddressFamily == AddressFamily.InterNetwork)
        .Select(g => g.Address.ToString())
        .Where(ip => Contains(cidr, ip))
        .MinBy(ip => NetworkKey($"{ip}/32"));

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
    /// Whether the subnet of the last session is still a good start. One the
    /// user typed is. One of this computer's own networks is only while the
    /// computer is on it: after that, the same scan would find nothing.
    /// </summary>
    internal static bool KeepsSavedSubnet(string saved, bool wasAttached, IReadOnlyList<LocalSubnet> networks) =>
        !string.IsNullOrWhiteSpace(saved) && (!wasAttached || IsAttached(saved, networks));

    /// <summary>
    /// Whether <paramref name="cidr"/> is exactly one of these networks, also
    /// when written with a host's address (192.168.1.20/24).
    /// </summary>
    internal static bool IsAttached(string cidr, IEnumerable<LocalSubnet> networks) =>
        NetworkValidation.TryParseCidr(cidr, out _) && networks.Any(s => NetworkKey(s.Cidr) == NetworkKey(cidr));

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
    /// The adapter with the best default route, or null without one. Several
    /// can have one: Wi-Fi next to a cable, or a VPN that keeps its own as a
    /// spare. Windows uses the one with the lowest metric.
    /// </summary>
    private static uint? DefaultRouteInterface()
    {
        uint size = 0;
        GetIpForwardTable(null, ref size, false);
        byte[] table = new byte[size + 10 * RouteSize]; // room for routes added in between
        size = (uint)table.Length;
        if (GetIpForwardTable(table, ref size, false) != 0)
        {
            return null;
        }

        uint? best = null;
        uint bestMetric = uint.MaxValue;
        uint count = BitConverter.ToUInt32(table, 0);
        for (int i = 0; i < count; i++)
        {
            // MIB_IPFORWARDROW: destination, mask, ..., adapter at 16, metric
            // (the route's and the adapter's together) at 36.
            int row = 4 + i * RouteSize;
            bool isDefault = BitConverter.ToUInt64(table, row) == 0;
            uint metric = BitConverter.ToUInt32(table, row + 36);
            if (isDefault && metric < bestMetric)
            {
                best = BitConverter.ToUInt32(table, row + 16);
                bestMetric = metric;
            }
        }

        return best;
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
