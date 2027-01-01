using System;
using System.IO;
using System.Linq;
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
        history.Record(Router, network, mac, "1-1024", [new PortResult(port)]);

    public void Dispose() => Directory.Delete(folder, recursive: true);

    [Fact]
    public void A_result_is_back_on_its_own_network_after_a_restart()
    {
        Record(Launch(), Home);
        Assert.True(Launch().TryGet(Router, Home, Mac, out HostPortHistory? saved));
        Assert.Equal([80], saved.OpenPorts.Select(p => p.Port));
        Assert.Equal("1-1024", saved.PortRange);
        Assert.Equal(now, saved.ScannedAt);
    }

    [Fact]
    public void Another_network_with_the_same_subnet_does_not_show_it()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        Assert.False(history.TryGet(Router, Cafe, null, out _));
        Assert.False(Launch().TryGet(Router, Cafe, null, out _));
    }

    [Fact]
    public void Each_network_keeps_its_own_result()
    {
        ScanHistoryService history = Launch();
        Record(history, Home, port: 80);
        Record(history, Cafe, mac: null, port: 443);

        ScanHistoryService next = Launch();
        Assert.True(next.TryGet(Router, Home, null, out HostPortHistory? home));
        Assert.True(next.TryGet(Router, Cafe, null, out HostPortHistory? cafe));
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
        Assert.Equal(expected, history.TryGet(Router, Home, macNow, out _));
    }

    [Fact]
    public void On_an_unrecognised_network_nothing_saved_is_shown()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        Assert.False(history.TryGet(Router, null, null, out _));
    }

    [Fact]
    public void A_result_of_an_unrecognised_network_lasts_until_the_network_changes()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        Record(history, null);
        Assert.True(history.TryGet(Router, null, null, out _));
        Assert.False(Launch().TryGet(Router, null, null, out _)); // not saved

        history.ForgetUnrecognised();
        Assert.False(history.TryGet(Router, null, null, out _));
        Assert.True(history.TryGet(Router, Home, null, out _));
    }

    [Fact]
    public void Results_of_older_versions_are_never_shown()
    {
        File.WriteAllText(FilePath,
            """[{"IpAddress":"192.168.1.1","ScannedAt":"2026-12-31T10:00:00","PortRange":"1-1024","OpenPorts":[{"Port":80}]}]""");
        ScanHistoryService history = Launch();
        Assert.False(history.TryGet(Router, Home, null, out _));
        Assert.False(history.TryGet(Router, null, null, out _));
    }

    [Fact]
    public void Old_results_are_forgotten()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);

        now += ScanHistoryService.MaxAge;
        Assert.True(history.TryGet(Router, Home, null, out _));

        now += TimeSpan.FromMinutes(1);
        Assert.False(history.TryGet(Router, Home, null, out _)); // the app was open all the time
        Assert.False(Launch().TryGet(Router, Home, null, out _));

        history.Record("192.168.1.2", Home, null, "1-1024", []);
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
        Assert.False(history.TryGet(Router, Home, null, out _));
        Record(history, Home);
        Assert.True(Launch().TryGet(Router, Home, null, out _));
    }

    [Fact]
    public void Clearing_removes_the_file()
    {
        ScanHistoryService history = Launch();
        Record(history, Home);
        history.Clear();
        Assert.False(history.TryGet(Router, Home, null, out _));
        Assert.False(File.Exists(FilePath));
    }
}

public class NetworkSnapshotTests
{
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
        NetworkSnapshot networks = NetworkSnapshot.Read();
        Assert.Null(networks.NetworkOf(ip));
        Assert.Null(networks.MacOf(ip));
    }

    [Fact]
    public void A_recognised_network_is_named_by_its_subnet_and_router()
    {
        // Passes without checking anything where no router's MAC address is known.
        NetworkSnapshot networks = NetworkSnapshot.Read();
        foreach (Attachment a in LocalNetwork.Attachments().Where(a => a.Router is not null))
        {
            if (networks.NetworkOf(a.Router!) is { } name)
            {
                Assert.Equal($"{a.Subnet.Cidr} {networks.MacOf(a.Router!)}", name);
                Assert.Equal(name, networks.NetworkOf(a.Address)); // this computer is on it, too
            }
        }
    }
}
