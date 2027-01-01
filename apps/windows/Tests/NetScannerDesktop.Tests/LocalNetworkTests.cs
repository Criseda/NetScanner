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
    [InlineData("192.168.1.0/24", true, true)]   // still on it
    [InlineData("192.168.68.0/24", true, false)] // was on it, and is not any more
    [InlineData("192.168.68.0/24", false, true)] // typed by the user
    [InlineData("", false, false)]
    public void Saved_subnet_is_kept_unless_the_computer_left_it(string saved, bool wasAttached, bool expected) =>
        Assert.Equal(expected, LocalNetwork.KeepsSavedSubnet(saved, wasAttached, [Wifi, HyperV]));

    [Fact]
    public void This_computers_networks_can_be_read()
    {
        List<LocalSubnet> networks = LocalNetwork.GetLocalSubnets();
        Assert.All(networks, s => Assert.True(NetworkValidation.TryParseCidr(s.Cidr, out _), s.Cidr));
        Assert.Equal(networks.Count, networks.Select(s => s.Cidr).Distinct().Count());
        Assert.DoesNotContain(networks.Skip(1), s => s.IsPrimary && !networks[0].IsPrimary);
    }
}
