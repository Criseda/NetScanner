using System;
using System.Collections.Generic;
using System.Linq;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class LocalNetworkTests
{
    private static readonly LocalSubnet HyperV = new("172.21.224.0/20", "vEthernet (Default Switch)", IsVirtual: true);
    private static readonly LocalSubnet Vmware = new("192.168.18.0/24", "VMware Network Adapter VMnet1", IsVirtual: true);
    private static readonly LocalSubnet Cable = new("10.0.0.0/24", "Ethernet");
    private static readonly LocalSubnet Wifi = new("192.168.1.0/24", "Wi-Fi", IsPrimary: true);

    [Fact]
    public void Default_route_is_first_and_virtual_networks_are_last() =>
        Assert.Equal([Wifi, Cable, HyperV, Vmware], LocalNetwork.InOrder([Vmware, HyperV, Cable, Wifi]));

    [Fact]
    public void A_virtual_switch_with_the_default_route_is_first()
    {
        // Hyper-V's external switch takes over the address of the real adapter.
        LocalSubnet external = new("192.168.1.0/24", "vEthernet (External)", IsPrimary: true, IsVirtual: true);
        Assert.Equal([external, Cable, HyperV], LocalNetwork.InOrder([HyperV, Cable, external]));
    }

    [Fact]
    public void Without_a_default_route_real_networks_are_still_before_virtual_ones() =>
        Assert.Equal([Cable, HyperV], LocalNetwork.InOrder([HyperV, Cable]));

    [Fact]
    public void A_network_on_two_adapters_is_listed_once_under_the_better_one()
    {
        LocalSubnet sameByCable = Wifi with { AdapterName = "Ethernet", IsPrimary = false };
        Assert.Equal([Wifi], LocalNetwork.InOrder([sameByCable, Wifi]));
    }

    [Theory]
    [InlineData("192.168.1.0/24", true)]
    [InlineData(" 192.168.1.20/24 ", true)] // the same network, written with a host's address
    [InlineData("192.168.1.0/25", false)]
    [InlineData("192.168.2.0/24", false)]
    [InlineData("0.0.0.0/0", false)]
    [InlineData("nonsense", false)]
    public void Attached_means_exactly_one_of_the_networks(string cidr, bool expected) =>
        Assert.Equal(expected, LocalNetwork.IsAttached(cidr, [HyperV, Wifi]));

    [Theory]
    [InlineData("172.21.224.0/20", true, "172.21.224.0/20")] // still on it
    [InlineData("192.168.68.0/24", true, "192.168.1.0/24")]  // was on it, and is not any more
    [InlineData("192.168.68.0/24", false, "192.168.68.0/24")] // typed by the user
    [InlineData("", false, "192.168.1.0/24")]
    public void Saved_subnet_is_offered_unless_the_computer_left_it(string saved, bool wasAttached, string expected) =>
        Assert.Equal(expected, LocalNetwork.SubnetToOffer(saved, wasAttached, [Wifi, HyperV]));

    [Theory]
    [InlineData("192.168.68.0/24", "10.0.0.0/24", "10.0.0.0/24")] // leave the box as it is
    [InlineData("192.168.68.0/24", "", "192.168.68.0/24")]
    [InlineData("", "", "")]
    public void Without_a_network_nothing_new_is_offered(string saved, string current, string expected) =>
        Assert.Equal(expected, LocalNetwork.SubnetToOffer(saved, true, [], current));

    [Fact]
    public void The_lowest_metric_has_the_default_route()
    {
        // As with a VPN that takes all traffic: its own route is not in the list.
        LocalSubnet wifi = Wifi with { IsPrimary = false };
        Assert.Equal([Wifi, Cable, HyperV],
            LocalNetwork.InOrder(LocalNetwork.MarkPrimary([(HyperV, null), (Cable, 9000), (wifi, 50)])));
    }

    [Fact]
    public void A_vpn_that_looks_like_ethernet_does_not_hide_the_real_network()
    {
        LocalSubnet vpn = new("10.8.0.0/24", "Ethernet 2", IsVirtual: true);
        LocalSubnet wifi = Wifi with { IsPrimary = false };
        Assert.Equal([Wifi, vpn], LocalNetwork.InOrder(LocalNetwork.MarkPrimary([(vpn, 2), (wifi, 50)])));
    }

    [Fact]
    public void A_virtual_switch_is_primary_when_no_real_adapter_has_a_default_route()
    {
        LocalSubnet external = new("192.168.1.0/24", "vEthernet (External)", IsVirtual: true);
        Assert.Equal([external with { IsPrimary = true }, Cable, HyperV],
            LocalNetwork.InOrder(LocalNetwork.MarkPrimary([(HyperV, null), (Cable, null), (external, 25)])));
    }

    [Fact]
    public void Without_a_default_route_no_network_is_primary()
    {
        Assert.DoesNotContain(LocalNetwork.MarkPrimary([(Cable, null), (HyperV, null)]), s => s.IsPrimary);
        Assert.Empty(LocalNetwork.MarkPrimary([]));
    }

    [Fact]
    public void This_computers_networks_can_be_read()
    {
        List<LocalSubnet> networks = LocalNetwork.GetLocalSubnets();
        Assert.All(networks, s => Assert.True(NetworkValidation.TryParseCidr(s.Cidr, out _), s.Cidr));
        Assert.Equal(networks.Count, networks.Select(s => s.Cidr).Distinct().Count());
        Assert.DoesNotContain(networks.Skip(1), s => s.IsPrimary && !networks[0].IsPrimary);
    }
}
