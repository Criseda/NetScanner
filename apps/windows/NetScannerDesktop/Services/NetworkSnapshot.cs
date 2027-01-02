using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;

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
    public static NetworkSnapshot Empty { get; } = new([], new HashSet<string>());

    private readonly IReadOnlyList<Attachment> attachments;

    private readonly IReadOnlySet<string> ownAddresses;

    private NetworkSnapshot(IReadOnlyList<Attachment> attachments, IReadOnlySet<string> ownAddresses)
    {
        this.attachments = attachments;
        this.ownAddresses = ownAddresses;
    }

    /// <summary>
    /// The last one that was read, for what cannot wait for a new one. The
    /// Discovery page reads one whenever the networks change.
    /// </summary>
    public static NetworkSnapshot Latest => latest;

    private static readonly Lock Sync = new();
    private static volatile NetworkSnapshot latest = Empty;
    private static int startedReads, latestRead;

    /// <summary>
    /// Takes a moment with many adapters, and Windows can take long to answer
    /// while it is busy: see <see cref="ReadAsync"/>. Several can run at a time,
    /// so this gives the one that started last of those that are done.
    /// </summary>
    public static NetworkSnapshot Read()
    {
        int read = Interlocked.Increment(ref startedReads);
        NetworkInterface[] adapters = NetworkInterface.GetAllNetworkInterfaces(); // The slow part, so only once.
        var snapshot = new NetworkSnapshot(LocalNetwork.Attachments(adapters), LocalNetwork.OwnAddresses(adapters));
        lock (Sync)
        {
            if (read > latestRead)
            {
                latestRead = read;
                latest = snapshot;
            }

            return latest;
        }
    }

    /// <summary>As <see cref="Read"/>, without the window waiting for it.</summary>
    public static Task<NetworkSnapshot> ReadAsync() => Task.Run(Read);

    /// <summary>As <see cref="LocalNetwork.GetLocalSubnets"/> lists them.</summary>
    public List<LocalSubnet> LocalSubnets() => LocalNetwork.SubnetsOf(attachments);

    /// <summary>Whether <paramref name="ip"/> is one of this computer's own addresses.</summary>
    public bool IsThisPc(string ip) =>
        ownAddresses.Contains(ip) || (IPAddress.TryParse(ip, out IPAddress? address) && IPAddress.IsLoopback(address));

    /// <summary>
    /// Where <paramref name="ip"/> is, seen from this computer. A host behind
    /// the router counts to the router's network, which decides who has that
    /// address.
    /// </summary>
    public HostPlace PlaceOf(string ip)
    {
        if (NetworkValidation.NormalizeIpv4(ip) is not { } address)
        {
            return default;
        }

        Route? route = Route.To(address);

        // The route to this computer's own address is the loopback adapter.
        string neighbor = route?.Router ?? address;
        Attachment? via = attachments.FirstOrDefault(a => a.Address == address) ??
            attachments.FirstOrDefault(a => a.AdapterIndex == route?.Adapter && LocalNetwork.Contains(a.Subnet.Cidr, neighbor));
        if (via is null)
        {
            return new HostPlace(null, null, route);
        }

        string? network = HostPlace.NetworkId(
            via.Subnet.Cidr, via.Router is null ? null : Neighbor(via.AdapterIndex, via.Router));
        return new HostPlace(network, neighbor == address ? Neighbor(via.AdapterIndex, address) : null, route);
    }

    /// <summary>
    /// How this computer is connected to a range it is on, or to a part of it;
    /// null for one that is behind a router. Of a cable and Wi-Fi on the same
    /// network, the one that Windows uses.
    /// </summary>
    internal Attachment? AttachmentOf(string cidr)
    {
        uint? adapter = NetworkValidation.FirstHost(cidr) is { } first ? Route.To(first)?.Adapter : null;

        // To an address of its own, this computer goes over the loopback adapter.
        return LocalNetwork.On(cidr, attachments, adapter == NetworkInterface.LoopbackInterfaceIndex ? null : adapter);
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

    /// <summary>NlnsIncomplete. It and NlnsUnreachable, below it, have no usable address.</summary>
    private const uint NeighborIncomplete = 1;

    [DllImport("iphlpapi.dll")]
    private static extern uint GetIpNetEntry2([In, Out] byte[] row);
}

/// <summary>Where a host is, as far as known.</summary>
/// <param name="Network">
/// The network, as "192.168.1.0/24 00:11:22:33:44:55". Null when it cannot be
/// recognised: it has no router, the router's MAC address is not known, or the
/// way there is a VPN tunnel.
/// </param>
/// <param name="Mac">The host's own MAC address, on a network this computer is on.</param>
/// <param name="Route">The way there; null without one.</param>
public readonly record struct HostPlace(string? Network, string? Mac, Route? Route)
{
    /// <summary>
    /// What a network is recognised by. The macOS app is to use the same
    /// rule, and <c>protocol/networks.json</c> has examples for both.
    /// </summary>
    public static string? NetworkId(string subnet, string? routerMac) =>
        string.IsNullOrEmpty(routerMac) ? null : $"{subnet} {routerMac.ToLowerInvariant()}";

    /// <summary>
    /// Whether both are on the same network, as far as known: one that cannot
    /// be recognised is taken for the same while the way there is.
    /// </summary>
    public bool IsSameNetworkAs(HostPlace other) => Network is not null && other.Network is not null
        ? Network == other.Network
        : Route is not null && Route == other.Route;
}

/// <summary>
/// How this computer reaches a host: through which adapter and router (null
/// when directly), and with which address of its own. As long as it stays
/// the same, the computer is still on the same network.
/// </summary>
public sealed record Route(uint Adapter, string? Router, string Source)
{
    /// <param name="ip">As <see cref="NetworkValidation.NormalizeIpv4"/> writes it.</param>
    public static Route? To(string ip)
    {
        // SOCKADDR_INET: address family at 0, address at 4.
        byte[] destination = new byte[28];
        destination[0] = 2; // AF_INET
        IPAddress.Parse(ip).TryWriteBytes(destination.AsSpan(4), out _);

        // MIB_IPFORWARD_ROW2: adapter at 8, next hop (a SOCKADDR_INET) at 44.
        byte[] row = new byte[104];
        byte[] source = new byte[28];
        if (GetBestRoute2(0, 0, null, destination, 0, row, source) != 0)
        {
            return null;
        }

        var router = new IPAddress(row.AsSpan(48, 4));
        return new Route(
            BitConverter.ToUInt32(row, 8),
            router.Equals(IPAddress.Any) ? null : router.ToString(),
            new IPAddress(source.AsSpan(4, 4)).ToString());
    }

    [DllImport("iphlpapi.dll")]
    private static extern uint GetBestRoute2(
        nint luid, uint adapter, byte[]? from, byte[] destination, uint options, [Out] byte[] route, [Out] byte[] source);
}

/// <summary>
/// Notices when the way to a host changes, even if it changes back: results
/// that arrived meanwhile could be from either network.
/// </summary>
public sealed class RouteWatch : IDisposable
{
    private readonly string ip;
    private readonly Route? start;
    private volatile bool changed;

    public RouteWatch(string ip)
    {
        this.ip = ip;
        start = Route.To(ip);
        NetworkChange.NetworkAddressChanged += Check;
    }

    public bool HasChanged
    {
        get
        {
            Check(null, EventArgs.Empty);
            return changed;
        }
    }

    private void Check(object? sender, EventArgs e) => changed |= Route.To(ip) != start;

    public void Dispose() => NetworkChange.NetworkAddressChanged -= Check;
}

/// <summary>Where a host is while it is scanned, to keep the result with its network.</summary>
public sealed class PlaceWatch : IDisposable
{
    private readonly string ip;
    private readonly RouteWatch route;
    private readonly string? network;

    /// <summary>Starts to watch, without the window waiting for it.</summary>
    public static Task<PlaceWatch> StartAsync(string ip) => Task.Run(() => new PlaceWatch(ip));

    public PlaceWatch(string ip)
    {
        this.ip = ip;
        route = new RouteWatch(ip);
        network = NetworkSnapshot.Read().PlaceOf(ip).Network;
    }

    /// <summary>
    /// Null when the computer changed networks meanwhile: the result could be
    /// from either. The router's MAC address may be known only before or only
    /// after; that is no change.
    /// </summary>
    public HostPlace? Stayed()
    {
        HostPlace place = NetworkSnapshot.Read().PlaceOf(ip);
        place = place with { Network = place.Network ?? network };
        return !route.HasChanged && (network is null || network == place.Network) ? place : null;
    }

    public Task<HostPlace?> StayedAsync() => Task.Run(Stayed);

    public void Dispose() => route.Dispose();
}
