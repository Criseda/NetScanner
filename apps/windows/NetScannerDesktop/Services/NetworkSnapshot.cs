using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Runtime.InteropServices;

namespace NetScannerDesktop.Services;

/// <summary>
/// The networks this computer is on at one moment, to tell which network an
/// address belongs to. The subnet alone does not say: a great many networks
/// are 192.168.1.0/24. Together with the MAC address of the router it does.
/// <para>
/// Only reads what Windows already knows. Nothing is sent.
/// </para>
/// </summary>
public sealed class NetworkSnapshot
{
    public static NetworkSnapshot Empty { get; } = new([]);

    private readonly IReadOnlyList<Attachment> attachments;

    private NetworkSnapshot(IReadOnlyList<Attachment> attachments) => this.attachments = attachments;

    public static NetworkSnapshot Read() => new(LocalNetwork.Attachments());

    /// <summary>
    /// The network through which this computer reaches <paramref name="ip"/>,
    /// as "192.168.1.0/24 00:11:22:33:44:55". A host behind the router counts
    /// to the router's network, which decides who has that address. Null when
    /// the network cannot be recognised: it has no router, the router's MAC
    /// address is not known, or the way there is a VPN tunnel.
    /// </summary>
    public string? NetworkOf(string ip) =>
        Find(ip) is { Via: { Router: { } router } via } && Neighbor(via.AdapterIndex, router) is { } mac
            ? $"{via.Subnet.Cidr} {mac}"
            : null;

    /// <summary>The MAC address of a device on one of these networks, or null when not known.</summary>
    public string? MacOf(string ip) =>
        Find(ip) is { IsDirect: true, Via: { } via } ? Neighbor(via.AdapterIndex, ip.Trim()) : null;

    private (Attachment Via, bool IsDirect)? Find(string ip)
    {
        ip = ip.Trim();
        if (!NetworkValidation.IsValidIpv4(ip))
        {
            return null;
        }

        // The route to this computer's own address is the loopback adapter.
        if (attachments.FirstOrDefault(a => a.Address == ip) is { } own)
        {
            return (own, true);
        }

        byte[] route = new byte[56]; // MIB_IPFORWARDROW
        if (GetBestRoute(ToUInt32(ip), 0, route) != 0)
        {
            return null;
        }

        uint adapter = BitConverter.ToUInt32(route, 16);
        bool isDirect = BitConverter.ToUInt32(route, 20) != IndirectRoute;
        string neighbor = isDirect ? ip : new IPAddress(route.AsSpan(12, 4)).ToString();
        return attachments.FirstOrDefault(a => a.AdapterIndex == adapter && LocalNetwork.Contains(a.Subnet.Cidr, neighbor)) is { } via
            ? (via, isDirect)
            : null;
    }

    /// <summary>The MAC address in Windows' neighbor table, as "00:11:22:33:44:55".</summary>
    private static string? Neighbor(uint adapter, string ip)
    {
        // MIB_IPNET_ROW2: address family at 0, address at 4, adapter at 28,
        // MAC address at 40, its length at 72, state at 76.
        byte[] row = new byte[88];
        row[0] = 2; // AF_INET
        IPAddress.Parse(ip).TryWriteBytes(row.AsSpan(4), out _);
        BitConverter.TryWriteBytes(row.AsSpan(28), adapter);
        if (GetIpNetEntry2(row) != 0 ||
            BitConverter.ToUInt32(row, 72) != 6 ||
            BitConverter.ToUInt32(row, 76) <= NeighborIncomplete)
        {
            return null;
        }

        byte[] mac = row[40..46];
        return mac.All(b => b == 0) ? null : string.Join(':', mac.Select(b => b.ToString("x2")));
    }

    private static uint ToUInt32(string ip) => BitConverter.ToUInt32(IPAddress.Parse(ip).GetAddressBytes());

    /// <summary>MIB_IPROUTE_TYPE_INDIRECT: through a router.</summary>
    private const uint IndirectRoute = 4;

    /// <summary>NlnsIncomplete. It and NlnsUnreachable, below it, have no usable address.</summary>
    private const uint NeighborIncomplete = 1;

    [DllImport("iphlpapi.dll")]
    private static extern uint GetBestRoute(uint destination, uint source, [Out] byte[] route);

    [DllImport("iphlpapi.dll")]
    private static extern uint GetIpNetEntry2([In, Out] byte[] row);
}
