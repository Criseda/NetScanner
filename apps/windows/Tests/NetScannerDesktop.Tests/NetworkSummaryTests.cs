using System;
using System.Collections.Generic;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class NetworkSummaryTests
{
    private const string Range = "192.168.1.0/24";
    private static readonly DateTime Now = new(2026, 5, 4, 12, 0, 0);

    private static readonly Attachment Wifi = new(new LocalSubnet(Range, "Wi-Fi", IsPrimary: true), 7, "192.168.1.20", "192.168.1.1", 50);
    private static readonly Attachment Cable = new(new LocalSubnet(Range, "Ethernet"), 9, "192.168.1.21", "192.168.1.1", 25);
    private static readonly Attachment HyperV = new(new LocalSubnet("172.21.224.0/20", "vEthernet (Default Switch)", IsVirtual: true), 30, "172.21.224.1", null, null);

    private static readonly ListedScan Finished = new(Range, default)
    {
        EndedAt = Now.AddMinutes(-5), IsComplete = true, IsCompared = true, IsIdentified = true,
    };

    private static ListedScan Ended(bool isComplete = true, bool isCompared = false, bool identified = true) =>
        new ListedScan(Range, default).Ended(Now, null, isComplete, isCompared, identified);

    private static HostResult Host(string ip, string? name = null, string? vendor = null, string? kind = null, bool isNew = false)
    {
        var host = new HostResult(ip, "TCP", Now);
        host.ApplyDetail(new HostDetail(ip, name, null, vendor, kind));
        host.FirstSeen = isNew ? DateTime.Now : null;
        return host;
    }

    private static readonly List<HostResult> Hosts =
    [
        Host("192.168.1.1", name: "router"),
        Host("192.168.1.2", vendor: "Example Inc", isNew: true),
        Host("192.168.1.3", kind: "phone"),
        Host("192.168.1.4", isNew: true),
        Host("192.168.1.5", vendor: "Private"), // the manufacturer is not disclosed, so the list shows no more either
    ];

    [Fact]
    public void A_finished_scan_has_every_figure_and_fact() => Assert.Equal(
        new NetworkSummary(Range)
        {
            Devices = "5", New = "2", Unidentified = "2", LastScan = "5 minutes ago",
            Network = "Wi-Fi", ThisPc = "192.168.1.20", Router = "192.168.1.1",
        },
        NetworkSummary.Of(Range, Finished, Hosts, Wifi, Now));

    [Fact]
    public void This_pc_is_identified()
    {
        HostResult own = Host("192.168.1.20");
        Assert.True(own.IsUnidentified);
        own.IsThisPc = true;
        Assert.False(own.IsUnidentified);
    }

    [Fact]
    public void Before_a_scan_there_are_only_facts() => Assert.Equal(
        new NetworkSummary(Range) { Network = "Wi-Fi", ThisPc = "192.168.1.20", Router = "192.168.1.1" },
        NetworkSummary.Of(Range, null, [], Wifi, Now));

    [Fact]
    public void A_range_this_pc_is_not_on_has_no_connection() => Assert.Equal(
        new NetworkSummary("10.9.0.0/24"), NetworkSummary.Of("10.9.0.0/24", null, [], on: null, Now));

    [Fact]
    public void A_running_scan_only_counts_devices() => Assert.Equal(
        new NetworkSummary(Range) { Devices = "5" },
        NetworkSummary.Of(Range, new ListedScan(Range, default), Hosts, on: null, Now));

    [Fact]
    public void A_stopped_scan_does_not_say_what_is_new_or_unidentified() => Assert.Equal(
        new NetworkSummary(Range) { Devices = "5", LastScan = "Just now" },
        NetworkSummary.Of(Range, new ListedScan(Range, default) { EndedAt = Now }, Hosts, on: null, Now));

    [Fact]
    public void Nothing_found_only_counts_when_the_scan_finished()
    {
        Assert.Equal("0", NetworkSummary.Of(Range, Finished, [], on: null, Now).Devices);
        Assert.Equal(new NetworkSummary(Range), NetworkSummary.Of(Range, Ended(isComplete: false), [], NetworkSnapshot.Empty, Now));
    }

    [Fact]
    public void After_a_scan_that_ended_early_without_a_device_the_next_subnet_counts()
    {
        Assert.Equal("10.9.0.0/24", NetworkSummary.Of("10.9.0.0/24", Ended(isComplete: false), [], NetworkSnapshot.Empty, Now)!.Range);
        Assert.Equal(Range, NetworkSummary.Of("10.9.0.0/24", Ended(), [], NetworkSnapshot.Empty, Now)!.Range);
        Assert.Equal(Range, NetworkSummary.Of("10.9.0.0/24", new ListedScan(Range, default), [], NetworkSnapshot.Empty, Now)!.Range);
    }

    [Fact]
    public void Unidentified_is_only_known_when_the_scan_identified_its_devices()
    {
        Assert.Equal("2", NetworkSummary.Of(Range, Ended(), Hosts, on: null, Now).Unidentified);
        Assert.Null(NetworkSummary.Of(Range, Ended(identified: false), Hosts, on: null, Now).Unidentified);
        Assert.Null(NetworkSummary.Of(Range, Ended(isComplete: false), Hosts, on: null, Now).Unidentified);
    }

    [Theory]
    [InlineData(true, true, "2", "2")]
    [InlineData(false, false, null, null)]
    public void A_saved_scan_says_what_it_compared_and_identified(bool compared, bool identified, string? isNew, string? unidentified)
    {
        var saved = new SavedScan { Subnet = Range, ScannedAt = Now.AddHours(-2), IsCompared = compared, IsIdentified = identified };
        NetworkSummary summary = NetworkSummary.Of(Range, ListedScan.From(saved, default), Hosts, on: null, Now);
        Assert.Equal(("5", isNew, unidentified, "2 hours ago"), (summary.Devices, summary.New, summary.Unidentified, summary.LastScan));
    }

    [Fact]
    public void While_a_saved_list_is_scanned_again_only_its_devices_and_age_are_known() => Assert.Equal(
        new NetworkSummary(Range) { Devices = "5", LastScan = "5 minutes ago" },
        NetworkSummary.Of(Range, Finished.Updating(), Hosts, on: null, Now));

    [Fact]
    public void Clearing_the_history_takes_the_figure_of_new_devices_away()
    {
        NetworkSummary summary = NetworkSummary.Of(Range, Finished.WithoutHistory(), Hosts, on: null, Now);
        Assert.Null(summary.New);
        Assert.Equal("2", summary.Unidentified);
    }

    [Fact]
    public void A_network_that_is_only_recognised_after_the_scan_is_the_place_of_the_scan()
    {
        var unknown = new HostPlace(null, null, new Route(7, null, "192.168.1.20"));
        var home = unknown with { Network = $"{Range} 02:00:00:00:00:01" };
        var other = unknown with { Network = $"{Range} 02:00:00:00:00:02" };
        ListedScan End(HostPlace start, HostPlace? now) => new ListedScan(Range, start).Ended(Now, now, true, true, true);

        Assert.Equal(home, End(unknown, home).Place);
        Assert.Equal(unknown, End(unknown, null).Place); // the computer moved meanwhile
        Assert.Equal(home, End(home, other).Place);
    }

    [Fact]
    public void New_is_unknown_on_a_network_that_cannot_be_recognised()
    {
        NetworkSummary summary = NetworkSummary.Of(Range, Finished with { IsCompared = false }, Hosts, on: null, Now);
        Assert.Null(summary.New);
        Assert.Equal("2", summary.Unidentified);
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("192.168.1")]
    public void Without_a_subnet_there_is_no_summary(string? subnet) =>
        Assert.Null(NetworkSummary.Of(subnet, null, [], NetworkSnapshot.Empty, Now));

    [Fact]
    public void The_subnet_is_written_as_a_range() =>
        Assert.Equal(Range, NetworkSummary.Of(" 192.168.1.20/24 ", null, [], NetworkSnapshot.Empty, Now)!.Range);

    [Fact]
    public void The_listed_scan_goes_before_the_subnet_that_is_typed() =>
        Assert.Equal(Range, NetworkSummary.Of("10.9.0.0/24", Finished, Hosts, NetworkSnapshot.Empty, Now)!.Range);

    [Theory]
    [InlineData("192.168.1.0/24", "192.168.1.20")]
    [InlineData("192.168.1.128/25", "192.168.1.20")] // a part of it
    [InlineData("192.168.0.0/16", null)] // more than it, and not known to be reached over it
    [InlineData("172.21.224.0/20", "172.21.224.1")]
    [InlineData("192.168.2.0/24", null)]
    [InlineData("nonsense", null)]
    public void A_range_is_matched_to_the_network_it_is_on(string range, string? address) =>
        Assert.Equal(address, LocalNetwork.On(range, [HyperV, Wifi], adapter: null)?.Address);

    [Fact]
    public void A_larger_range_is_on_the_network_it_is_reached_over() =>
        Assert.Equal(Wifi, LocalNetwork.On("192.168.0.0/16", [HyperV, Wifi], adapter: 7));

    [Theory]
    [InlineData("192.168.1.128/25")]
    [InlineData("192.168.1.0/24")]
    public void A_range_that_a_VPN_took_over_is_not_on_the_network_around_it(string range) =>
        Assert.Null(LocalNetwork.On(range, [HyperV, Wifi], adapter: 30));

    [Fact]
    public void A_virtual_network_inside_a_range_behind_the_router_does_not_count() =>
        Assert.Null(LocalNetwork.On("172.21.0.0/16", [HyperV, Wifi], adapter: 7));

    [Fact]
    public void Of_two_connections_the_one_in_use_counts()
    {
        Assert.Equal(Cable, LocalNetwork.On(Range, [Wifi, Cable], adapter: 9));
        Assert.Equal(Wifi, LocalNetwork.On(Range, [Cable, Wifi], adapter: 7));
    }

    [Fact]
    public void A_scan_of_a_network_that_was_left_keeps_its_figures_only()
    {
        // The same range, but on another network now: its router and address are not those of the scan.
        var scan = Finished with { Place = new HostPlace($"{Range} 02:00:00:00:00:01", null, null) };
        NetworkSummary summary = NetworkSummary.Of(Range, scan, Hosts, NetworkSnapshot.Empty, Now)!;
        Assert.Equal("5", summary.Devices);
        Assert.Null(summary.ThisPc);
        Assert.Null(summary.Router);
    }
}
