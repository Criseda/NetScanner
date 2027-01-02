using System;
using System.IO;
using System.Linq;
using System.Net.NetworkInformation;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public sealed class ScanHistoryTests : IDisposable
{
    // Two networks with the same subnet: only the router tells them apart.
    private const string Home = "192.168.1.0/24 00:11:22:33:44:55";
    private const string Cafe = "192.168.1.0/24 66:77:88:99:aa:bb";
    private const string Router = "192.168.1.1";
    private const string Mac = "00:11:22:33:44:55";

    private readonly string folder = Directory.CreateTempSubdirectory("netscanner-tests").FullName;
    private DateTime now = new(2027, 1, 1, 12, 0, 0, DateTimeKind.Local);

    private string FilePath => Path.Combine(folder, "history.json");

    /// <summary>A new service reads the file, as the next launch does.</summary>
    private ScanHistoryService Launch() => new(FilePath, () => now);

    private static void Record(ScanHistoryService history, string? network, string? mac = Mac, int port = 80) =>
        history.Record(Router, At(network, mac), "1-1024", [new PortResult(port)]);

    private static readonly Route Direct = new(4, null, "192.168.1.20");

    private static HostPlace At(string? network, string? mac, Route? route = null) => new(network, mac, route ?? Direct);

    public void Dispose() => Directory.Delete(folder, recursive: true);

    [Fact]
    public void A_result_is_back_on_its_own_network_after_a_restart()
    {
        Record(Launch(), Home);
        Assert.True(Launch().TryGet(Router, At(Home, Mac), out HostPortHistory? saved));
        Assert.Equal([80], saved.OpenPorts.Select(p => p.Port));
        Assert.Equal("1-1024", saved.PortRange);
        Assert.Equal(now, saved.ScannedAt);
    }

    [Fact]
    public void A_saved_result_knows_its_web_pages()
    {
        Launch().Record(Router, At(Home, Mac), "1-1024",
            [new PortResult(8123, "Home Assistant", Category: "home", Web: "http"), new PortResult(10000, "Webmin / NDMP", Category: "web", Web: "https")]);
        Assert.True(Launch().TryGet(Router, At(Home, Mac), out HostPortHistory? saved));
        Assert.Equal(["http://192.168.1.1:8123", "https://192.168.1.1:10000"],
            saved.OpenPorts.Where(p => p.IsWebPort).Select(p => p.WebAddress(Router)));
    }

    [Fact]
    public void A_result_saved_before_the_engine_named_web_pages_still_opens_them()
    {
        File.WriteAllText(FilePath, $$"""
            [{"IpAddress":"{{Router}}","Network":"{{Home}}","ScannedAt":"2026-12-31T10:00:00","PortRange":"1-9000","OpenPorts":[
              {"Port":22,"Service":"SSH","Iana":"ssh","Description":null,"Category":"remote","HasServiceData":true},
              {"Port":80,"Service":"HTTP","Iana":"http","Description":null,"Category":"web","HasServiceData":true},
              {"Port":8443,"Service":"HTTPS alt","Iana":"pcsync-https","Description":null,"Category":"web","HasServiceData":true}]}]
            """);
        Assert.True(Launch().TryGet(Router, At(Home, null), out HostPortHistory? saved));
        Assert.Equal(3, saved.OpenPorts.Count);
        Assert.Equal(["http://192.168.1.1:80", "https://192.168.1.1:8443"],
            saved.OpenPorts.Where(p => p.IsWebPort).Select(p => p.WebAddress(Router)));
    }

    [Fact]
    public void Another_network_with_the_same_subnet_does_not_show_it()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        Assert.False(history.TryGet(Router, At(Cafe, null), out _));
        Assert.False(Launch().TryGet(Router, At(Cafe, null), out _));
    }

    [Fact]
    public void Each_network_keeps_its_own_result()
    {
        ScanHistoryService history = Launch();
        Record(history, Home, port: 80);
        Record(history, Cafe, mac: null, port: 443);

        ScanHistoryService next = Launch();
        Assert.True(next.TryGet(Router, At(Home, null), out HostPortHistory? home));
        Assert.True(next.TryGet(Router, At(Cafe, null), out HostPortHistory? cafe));
        Assert.Equal(80, home.OpenPorts.Single().Port);
        Assert.Equal(443, cafe.OpenPorts.Single().Port);
    }

    [Theory]
    [InlineData(Mac, "00:11:22:33:44:55", true)]
    [InlineData(Mac, "00:11:22:33:44:5F", false)] // another device has the address now
    [InlineData("AA:BB:CC:DD:EE:FF", "aa:bb:cc:dd:ee:ff", true)]
    [InlineData(Mac, null, true)] // unknown says nothing
    [InlineData(null, Mac, true)]
    public void A_result_belongs_to_its_device(string? macThen, string? macNow, bool expected)
    {
        ScanHistoryService history = Launch();
        Record(history, Home, macThen);
        Assert.Equal(expected, history.TryGet(Router, At(Home, macNow), out _));
    }

    [Fact]
    public void On_an_unrecognised_network_nothing_saved_is_shown()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        Assert.False(history.TryGet(Router, At(null, null), out _));
    }

    [Fact]
    public void A_result_of_an_unrecognised_network_is_not_saved()
    {
        ScanHistoryService history = Launch();
        Record(history, null);
        Assert.True(history.TryGet(Router, At(null, null), out _));
        Assert.False(Launch().TryGet(Router, At(null, null), out _));
    }

    public static TheoryData<Route?> OtherRoutes => new()
    {
        new Route(9, null, "192.168.1.20"),         // another adapter
        new Route(4, null, "192.168.1.33"),         // another address of this computer
        new Route(4, "10.0.0.1", "192.168.1.20"),   // through a router
        null,                                       // no way there
    };

    [Theory]
    [MemberData(nameof(OtherRoutes))]
    public void A_result_of_an_unrecognised_network_lasts_while_the_route_stays(Route? other)
    {
        ScanHistoryService history = Launch();
        Record(history, null);
        Assert.False(history.TryGet(Router, new HostPlace(null, null, other), out _));

        history.ForgetUnrecognised(_ => Direct); // something else changed, such as WSL starting
        Assert.True(history.TryGet(Router, At(null, null), out _));

        history.ForgetUnrecognised(_ => other);
        Assert.False(history.TryGet(Router, At(null, null), out _)); // also when the route comes back
    }

    [Fact]
    public void Network_changes_keep_the_results_of_recognised_networks()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        history.ForgetUnrecognised(_ => null);
        Assert.True(history.TryGet(Router, At(Home, null), out _));
    }

    [Fact]
    public void A_result_still_shows_once_its_network_is_recognised()
    {
        ScanHistoryService history = Launch();
        Record(history, Home, port: 80);
        Record(history, null, port: 443);
        Assert.True(history.TryGet(Router, At(Home, null), out HostPortHistory? entry));
        Assert.Equal(443, entry.OpenPorts.Single().Port); // the newer one

        Record(history, Home, port: 22);
        Assert.True(history.TryGet(Router, At(Home, null), out entry));
        Assert.Equal(22, entry.OpenPorts.Single().Port);
    }

    [Fact]
    public void A_result_from_another_route_does_not_hide_the_one_of_this_network()
    {
        ScanHistoryService history = Launch();
        Record(history, Home, port: 80);
        history.Record(Router, At(null, null, new Route(9, null, "10.8.0.2")), "1-1024", [new PortResult(443)]); // over a VPN

        Assert.True(history.TryGet(Router, At(Home, null), out HostPortHistory? entry));
        Assert.Equal(80, entry.OpenPorts.Single().Port);
    }

    [Fact]
    public void An_address_with_leading_zeros_is_the_same_host()
    {
        ScanHistoryService history = Launch();
        history.Record("192.168.1.008", At(Home, null), "1-1024", []);
        Assert.True(history.TryGet("192.168.1.8", At(Home, null), out _));
        Assert.True(history.TryGet("192.168.001.08", At(Home, null), out _));
    }

    [Fact]
    public void Results_of_older_versions_are_never_shown()
    {
        File.WriteAllText(FilePath,
            """[{"IpAddress":"192.168.1.1","ScannedAt":"2026-12-31T10:00:00","PortRange":"1-1024","OpenPorts":[{"Port":80}]}]""");
        ScanHistoryService history = Launch();
        Assert.False(history.TryGet(Router, At(Home, null), out _));
        Assert.False(history.TryGet(Router, At(null, null), out _));
        Assert.DoesNotContain(Router, File.ReadAllText(FilePath));
    }

    [Fact]
    public void Opening_the_app_removes_old_results_from_the_disk()
    {
        Record(Launch(), Home);
        now += ScanHistoryService.MaxAge + TimeSpan.FromMinutes(1);
        Launch();
        Assert.DoesNotContain(Router, File.ReadAllText(FilePath));
    }

    [Fact]
    public void Old_results_are_forgotten()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);

        now += ScanHistoryService.MaxAge;
        Assert.True(history.TryGet(Router, At(Home, null), out _));

        now += TimeSpan.FromMinutes(1);
        Assert.False(history.TryGet(Router, At(Home, null), out _)); // the app was open all the time
        Assert.False(Launch().TryGet(Router, At(Home, null), out _));

        history.Record("192.168.1.2", At(Home, null), "1-1024", []);
        Assert.DoesNotContain("192.168.1.1\"", File.ReadAllText(FilePath)); // nor kept in the file
    }

    [Theory]
    [InlineData("")]
    [InlineData("not json")]
    [InlineData("null")]
    [InlineData("[null]")]
    [InlineData("""{"IpAddress":"192.168.1.1"}""")]
    public void A_damaged_file_is_an_empty_history(string content)
    {
        File.WriteAllText(FilePath, content);
        ScanHistoryService history = Launch();
        Assert.False(history.TryGet(Router, At(Home, null), out _));
        Record(history, Home);
        Assert.True(Launch().TryGet(Router, At(Home, null), out _));
    }

    /// <summary>Clear history during a scan: what was done before is not kept.</summary>
    [Fact]
    public void A_scan_from_before_the_history_was_cleared_is_not_kept()
    {
        ScanHistoryService history = Launch();
        int before = history.ClearCount;
        history.Clear();
        Assert.False(history.Record(Router, At(Home, Mac), "1-1024", [new PortResult(80)], before));
        Assert.False(history.TryGet(Router, At(Home, Mac), out _));
        Assert.False(File.Exists(FilePath));

        // One that started after that is.
        Assert.True(history.Record(Router, At(Home, Mac), "1-1024", [new PortResult(80)], history.ClearCount));
        Assert.True(Launch().TryGet(Router, At(Home, Mac), out _));
    }

    [Fact]
    public void Clearing_removes_the_file()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        history.Clear();
        Assert.False(history.TryGet(Router, At(Home, null), out _));
        Assert.False(File.Exists(FilePath));
    }
}

public class NetworkSnapshotTests
{
    [Fact]
    public void Networks_are_compared_by_name_and_else_by_the_way_there()
    {
        var route = new Route(3, null, "192.168.1.20");
        var other = new Route(7, null, "192.168.1.33");
        var home = new HostPlace("192.168.1.0/24 00:11:22:33:44:55", null, route);
        var cafe = new HostPlace("192.168.1.0/24 66:77:88:99:aa:bb", null, route);
        var unknown = new HostPlace(null, null, route);

        Assert.True(home.IsSameNetworkAs(home with { Route = other, Mac = "aa:bb:cc:dd:ee:ff" })); // from cable to Wi-Fi
        Assert.False(home.IsSameNetworkAs(cafe)); // the same addresses, also for this computer
        Assert.True(unknown.IsSameNetworkAs(home)); // the router's MAC address became known
        Assert.False(unknown.IsSameNetworkAs(home with { Route = other }));
        Assert.False(unknown.IsSameNetworkAs(unknown with { Route = other }));
        Assert.False(default(HostPlace).IsSameNetworkAs(default)); // no connection at all
    }

    [Fact]
    public void A_host_is_known_to_be_on_the_network_it_was_found_on()
    {
        NetworkSnapshot here = NetworkSnapshot.Read();
        var host = new HostResult("127.0.0.1", "TCP", DateTime.Now);
        Assert.True(host.IsOn(here)); // not known where

        host.FoundIn = here.PlaceOf(host.IpAddress);
        Assert.True(host.IsOn(here));
        host.FoundIn = new HostPlace(null, null, new Route(9, null, "192.168.1.20"));
        Assert.False(host.IsOn(here));
    }

    [Theory]
    [InlineData("192.168.1.0/24", "192.168.1.1", true)]
    [InlineData("192.168.1.0/24", "192.168.2.1", false)]
    [InlineData("172.21.224.0/20", "172.21.239.255", true)]
    [InlineData("172.21.224.0/20", "172.21.240.0", false)]
    public void A_network_contains_its_addresses(string cidr, string ip, bool expected) =>
        Assert.Equal(expected, LocalNetwork.Contains(cidr, ip));

    [Theory]
    [InlineData("127.0.0.1")]
    [InlineData("nonsense")]
    [InlineData("")]
    public void Addresses_outside_any_network_are_not_recognised(string ip)
    {
        HostPlace place = NetworkSnapshot.Read().PlaceOf(ip);
        Assert.Null(place.Network);
        Assert.Null(place.Mac);
    }

    [Fact]
    public void A_recognised_network_is_named_by_its_subnet_and_router()
    {
        // Passes without checking anything where no router's MAC address is known.
        NetworkSnapshot networks = NetworkSnapshot.Read();
        foreach (Attachment a in LocalNetwork.Attachments(NetworkInterface.GetAllNetworkInterfaces()).Where(a => a.Router is not null))
        {
            if (networks.PlaceOf(a.Router!) is { Network: { } name } router)
            {
                Assert.Equal($"{a.Subnet.Cidr} {router.Mac}", name);
                Assert.Equal(name, networks.PlaceOf(a.Address).Network); // this computer is on it, too
            }
        }
    }

    [Theory]
    [InlineData("192.168.1.008", "192.168.1.8")]
    [InlineData("192.168.1.010", "192.168.1.10")] // not octal
    [InlineData(" 10.0.0.1 ", "10.0.0.1")]
    [InlineData("1.2.3", null)]
    [InlineData(null, null)]
    public void Addresses_are_written_the_way_the_engine_reads_them(string? text, string? expected) =>
        Assert.Equal(expected, NetworkValidation.NormalizeIpv4(text));

    [Theory]
    [InlineData("192.168.1.008")]
    [InlineData("127.0.0.08")]
    [InlineData("255.255.255.255")]
    [InlineData("0.0.0.0")]
    public void Every_address_the_form_takes_can_be_looked_up(string ip) =>
        Assert.Null(Record.Exception(() => NetworkSnapshot.Read().PlaceOf(ip)));

    [Fact]
    public void The_route_to_this_computer_itself_does_not_change()
    {
        using var watch = new RouteWatch("127.0.0.1");
        Assert.Equal("127.0.0.1", Route.To("127.0.0.1")?.Source);
        Assert.False(watch.HasChanged);
    }
}
