using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using System.Text.Json;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public sealed class SavedScansTests : IDisposable
{
    private const string Home = "192.168.1.0/24 00:11:22:33:44:55";
    private const string Cafe = "192.168.1.0/24 66:77:88:99:aa:bb";
    private const string Subnet = "192.168.1.0/24";

    private readonly string folder = Directory.CreateTempSubdirectory("netscanner-tests").FullName;
    private DateTime now = new(2027, 1, 1, 12, 0, 0, DateTimeKind.Local);

    private string FilePath => Path.Combine(folder, "devices.json");

    /// <summary>As after a new launch: nothing but the file is left.</summary>
    private SavedScans Open() => new(FilePath, () => now);

    public void Dispose() => Directory.Delete(folder, recursive: true);

    private static HostResult Nas(string ip = "192.168.1.10")
    {
        var host = new HostResult(ip, "TCP", new DateTime(2027, 1, 1, 11, 59, 0, DateTimeKind.Local));
        host.ApplyDetail(new HostDetail(ip, "nas", "00:11:32:11:22:33", "Synology", "nas"));
        return host;
    }

    [Fact]
    public void Returns_the_devices_as_they_were()
    {
        Open().Record(Home, Subnet, [Nas(), new HostResult("192.168.1.25", "ARP", now)]);

        SavedScan saved = Open().Get(Home, Subnet)!;
        Assert.Equal(now, saved.ScannedAt);
        HostResult[] hosts = saved.ToHosts().ToArray();
        Assert.Equal(HostResult.FormatCsv([Nas()]), HostResult.FormatCsv(hosts[..1]));
        Assert.Equal(("192.168.1.25", "ARP", null), (hosts[1].IpAddress, hosts[1].Source, hosts[1].Hostname));
    }

    [Fact]
    public void Belongs_to_one_network_and_range()
    {
        Open().Record(Home, "192.168.1.7/24", [Nas()]);

        Assert.NotNull(Open().Get(Home, Subnet)); // the same range, written in another way
        Assert.Null(Open().Get(Cafe, Subnet));
        Assert.Null(Open().Get(null, Subnet));
        Assert.Null(Open().Get(Home, "192.168.1.0/28"));
        Assert.Null(Open().Get(Home, "not a subnet"));
    }

    [Fact]
    public void Nothing_is_saved_on_a_network_that_cannot_be_recognised()
    {
        Open().Record(null, Subnet, [Nas()]);
        Assert.False(File.Exists(FilePath));
    }

    [Fact]
    public void Only_the_last_scan_counts()
    {
        Open().Record(Home, Subnet, [Nas(), Nas("192.168.1.11")]);
        Open().Record(Cafe, Subnet, [Nas()]);
        Open().Record(Home, Subnet, [Nas()]);
        Assert.Equal(["192.168.1.10"], Open().Get(Home, Subnet)!.Hosts.Where(h => !h.IsMissing).Select(h => h.IpAddress));
        Assert.Single(Open().Get(Cafe, Subnet)!.Hosts);
    }

    [Fact]
    public void Nothing_found_and_nothing_known_is_not_saved()
    {
        Open().Record(Home, Subnet, []);
        Assert.Null(Open().Get(Home, Subnet));
    }

    [Fact]
    public void Devices_that_were_not_seen_are_kept_until_they_are_old()
    {
        var other = new HostResult("192.168.1.20", "TCP", now);
        Assert.Empty(Open().Record(Home, Subnet, [Nas(), other]).Missing);

        now += TimeSpan.FromDays(50);
        HostResult missing = Assert.Single(Open().Record(Home, Subnet, [new HostResult("192.168.1.20", "TCP", now)]).Missing);
        Assert.Equal(("nas", true, true), (missing.Hostname, missing.IsMissing, missing.IsSaved));
        Assert.Equal(Nas().FoundAt, missing.FoundAt); // when it was last seen

        // Saved too, and back in the list once it answers.
        Assert.Equal(missing.FoundAt, Open().Get(Home, Subnet)!.Hosts.Single(h => h.IsMissing).FoundAt);
        Assert.Empty(Open().Record(Home, Subnet, [Nas(), new HostResult("192.168.1.20", "TCP", now)]).Missing);

        // 90 days after it was last seen, although the scan itself is recent.
        now += TimeSpan.FromDays(41);
        Assert.Equal(["192.168.1.20"], Open().Get(Home, Subnet)!.Hosts.Select(h => h.IpAddress));
        Assert.DoesNotContain("nas", File.ReadAllText(FilePath));
    }

    /// <summary>The phone was not seen by the last scan, and the next one found it before it was stopped.</summary>
    [Theory]
    [InlineData("192.168.1.30", null, false)] // not identified yet
    [InlineData("192.168.1.31", "02:00:00:00:00:30", false)] // at another address
    [InlineData("192.168.1.30", "02:00:00:00:00:31", true)] // another device has its address
    [InlineData("192.168.1.31", "02:00:00:00:00:31", true)]
    public void A_device_that_a_stopped_scan_found_is_not_missing(string ip, string? mac, bool isMissing)
    {
        var phone = new HostResult("192.168.1.30", "ARP", now);
        phone.ApplyDetail(new HostDetail(phone.IpAddress, null, "02:00:00:00:00:30", null, null));
        Open().Record(Home, Subnet, [Nas(), phone]);
        Open().Record(Home, Subnet, [Nas()]);

        var found = new HostResult(ip, "ARP", now);
        found.ApplyDetail(new HostDetail(ip, null, mac, null, null));
        SavedScan saved = Open().Get(Home, Subnet)!;
        List<HostResult> listed = saved.ToHosts().Where(h => h.IsMissing).ToList();
        listed = saved.StillMissing(listed, [found]);
        Assert.Equal(isMissing ? ["192.168.1.30"] : [], listed.Select(h => h.IpAddress));

        // The next scan is stopped before it finds the device, whose row is still there.
        listed = saved.StillMissing(listed, [Nas()]);
        Assert.Equal(isMissing ? ["192.168.1.30"] : [], listed.Select(h => h.IpAddress));
    }

    [Fact]
    public void The_first_scan_of_a_range_has_nothing_to_compare_with()
    {
        Assert.False(Open().Record(Home, Subnet, [Nas()]).IsCompared);
        Assert.False(Open().Get(Home, Subnet)!.IsCompared);
        Assert.False(Open().Record(Cafe, Subnet, [Nas()]).IsCompared); // another network

        Assert.True(Open().Record(Home, Subnet, [Nas()]).IsCompared);
        Assert.True(Open().Get(Home, Subnet)!.IsCompared);
    }

    [Theory]
    [InlineData("192.168.0.0/16", true)]
    [InlineData("192.168.1.0/25", false)] // says nothing of the other half
    [InlineData("192.168.2.0/24", false)]
    public void Another_range_only_compares_when_it_had_all_of_this_one(string earlier, bool expected)
    {
        Open().Record(Home, earlier, [Nas()]);
        Assert.Equal(expected, Open().Record(Home, Subnet, [Nas()]).IsCompared);
    }

    [Fact]
    public void Ping_is_not_compared_with_what_the_usual_method_finds()
    {
        Open().Record(Home, Subnet, [Nas()], usedPing: true);
        Assert.False(Open().Record(Home, Subnet, [Nas()]).IsCompared);
        Assert.True(Open().Record(Home, Subnet, [Nas()], usedPing: true).IsCompared);
    }

    [Fact]
    public void Nothing_is_compared_when_the_file_cannot_be_read()
    {
        Open().Record(Home, Subnet, [Nas()]);
        using (new FileStream(FilePath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            Assert.False(Open().Record(Home, Subnet, [Nas()]).IsCompared);
        }

        Assert.False(Open().Record(null, Subnet, [Nas()]).IsCompared);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Whether_devices_were_identified_is_kept(bool identified)
    {
        Open().Record(Home, Subnet, [Nas()], identified: identified);
        Assert.Equal(identified, Open().Get(Home, Subnet)!.IsIdentified);
    }

    [Fact]
    public void A_file_from_before_does_not_say_what_was_compared_or_identified()
    {
        Open().Record(Home, Subnet, [Nas()]);
        Open().Record(Home, Subnet, [Nas()], identified: true);
        string text = File.ReadAllText(FilePath);
        string older = text.Replace("\"IsCompared\":true,", "").Replace("\"IsIdentified\":true,", "");
        Assert.DoesNotContain("IsCompared", older);
        Assert.DoesNotContain("IsIdentified", older);
        File.WriteAllText(FilePath, older);

        SavedScan saved = Open().Get(Home, Subnet)!;
        Assert.Equal((false, false), (saved.IsCompared, saved.IsIdentified));
    }

    /// <summary>The app scans whenever it opens, so the mark has to outlive the next scan.</summary>
    [Fact]
    public void A_new_device_stays_new_for_a_day()
    {
        now = DateTime.Now;
        Open().Record(Home, Subnet, [Nas()]);
        Assert.Equal([null], Open().Get(Home, Subnet)!.Hosts.Select(h => h.FirstSeen));

        var phone = new HostResult("192.168.1.30", "ARP", now);
        Open().Record(Home, Subnet, [Nas(), phone]);
        Assert.True(phone.IsNew);

        phone = new HostResult("192.168.1.30", "ARP", now);
        Open().Record(Home, Subnet, [Nas(), phone]);
        Assert.True(phone.IsNew);
        Assert.Equal([false, true], Open().Get(Home, Subnet)!.ToHosts().Select(h => h.IsNew));

        phone.FirstSeen = now - DeviceChanges.NewFor;
        Assert.False(phone.IsNew);
    }

    /// <summary>The cases in <c>protocol/device-changes.json</c>, which are for both apps.</summary>
    [Fact]
    public void Tells_new_and_missing_devices_as_agreed()
    {
        using JsonDocument cases = JsonDocument.Parse(File.ReadAllText(Example("device-changes.json")));
        Assert.NotEqual(0, cases.RootElement.GetArrayLength());
        foreach (JsonElement c in cases.RootElement.EnumerateArray())
        {
            string name = c.GetProperty("case").GetString()!;
            Open().Clear();
            foreach (JsonElement earlier in c.GetProperty("earlier_scans").EnumerateArray())
            {
                Scan(earlier);
                now += TimeSpan.FromHours(1);
            }

            var (found, missing) = Scan(c.GetProperty("scan"));
            Assert.True(Texts(c, "new").SequenceEqual(found.Where(h => h.FirstSeen == now).Select(h => h.IpAddress)), name);
            Assert.True(Texts(c, "not_seen").SequenceEqual(missing.Select(h => h.IpAddress)), name);
        }
    }

    private (HostResult[] Found, IReadOnlyList<HostResult> Missing) Scan(JsonElement scan)
    {
        HostResult[] found = scan.GetProperty("found").EnumerateArray().Select(d =>
        {
            var host = new HostResult(d.GetProperty("ip").GetString()!, "TCP", now);
            host.ApplyDetail(new HostDetail(host.IpAddress, null, d.GetProperty("mac").GetString(), null, null));
            return host;
        }).ToArray();
        return (found, Open().Record(Home, scan.GetProperty("range").GetString()!, found, scan.GetProperty("ping").GetBoolean()).Missing);
    }

    /// <summary>Then there is nothing to compare with, and not everything is new.</summary>
    [Fact]
    public void A_range_whose_devices_are_all_forgotten_is_forgotten()
    {
        Open().Record(Home, Subnet, [Nas()]);
        now += TimeSpan.FromDays(60);
        Assert.Single(Open().Record(Home, Subnet, []).Missing);
        now += TimeSpan.FromDays(35);
        Assert.Null(Open().Get(Home, Subnet));

        HostResult nas = Nas();
        Open().Record(Home, Subnet, [nas]);
        Assert.Null(nas.FirstSeen);
    }

    [Theory]
    [InlineData("192.168.1.0/24", "192.168.1.200", true)]
    [InlineData("192.168.1.0/24", "192.168.2.1", false)]
    [InlineData("192.168.1.50/32", "192.168.1.50", true)]
    [InlineData("0.0.0.0/0", "192.168.2.1", true)]
    public void Knows_what_a_range_covers(string cidr, string ip, bool covers) =>
        Assert.Equal(covers, NetworkValidation.Contains(cidr, ip));

    private static string[] Texts(JsonElement c, string property) =>
        c.GetProperty(property).EnumerateArray().Select(t => t.GetString()!).ToArray();

    [Fact]
    public void Says_what_changed_wherever_a_device_is_written_out()
    {
        HostResult isNew = Nas(), missing = Nas(), other = Nas();
        isNew.FirstSeen = DateTime.Now;
        missing.IsMissing = true;

        Assert.Equal(["status", "new", "not_seen", ""],
            HostResult.FormatCsv([isNew, missing, other]).TrimEnd().Split('\n').Select(l => l.TrimEnd('\r').Split(',')[^1]));
        Assert.Contains("nas, new, ", isNew.ToString());
        Assert.Contains("nas, not seen in this scan, ", missing.ToString());
        Assert.Contains("Status: New", isNew.AllDetailsText);
        Assert.DoesNotContain("Status", other.AllDetailsText);
        Assert.True(isNew.Matches("new") && !other.Matches("new"));
    }

    [Fact]
    public void Old_and_cleared_results_are_gone_from_the_disk()
    {
        Open().Record(Home, Subnet, [Nas()]);
        now += ScanHistoryService.MaxAge + TimeSpan.FromMinutes(1);
        Assert.Null(Open().Get(Home, Subnet));
        Assert.DoesNotContain("nas", File.ReadAllText(FilePath));

        Open().Record(Home, Subnet, [Nas()]);
        Open().Clear();
        Assert.False(File.Exists(FilePath));
    }

    [Fact]
    public void Old_results_go_on_any_network()
    {
        Open().Record(Home, Subnet, [Nas()]);
        now += ScanHistoryService.MaxAge + TimeSpan.FromMinutes(1);
        Open().ForgetOld();
        Assert.DoesNotContain("nas", File.ReadAllText(FilePath));
    }

    [Fact]
    public void A_file_in_use_keeps_the_other_networks()
    {
        Open().Record(Home, Subnet, [Nas()]);
        using (new FileStream(FilePath, FileMode.Open, FileAccess.Read, FileShare.None))
        {
            Open().Record(Cafe, Subnet, [Nas()]);
            Assert.False(Open().Clear());
        }

        Assert.NotNull(Open().Get(Home, Subnet));
    }

    [Fact]
    public void Clearing_empties_a_file_that_cannot_be_deleted()
    {
        Open().Record(Home, Subnet, [Nas()]);
        File.WriteAllText(FilePath + ".tmp", "nas"); // left by a crash
        using (new FileStream(FilePath, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
        {
            Assert.True(Open().Clear());
        }

        Assert.Null(Open().Get(Home, Subnet));
        Assert.False(File.Exists(FilePath + ".tmp"));
        Assert.True(Open().Clear());
        Assert.True(Open().Clear()); // nothing there
    }

    /// <summary>Another device can have the address of a saved one by now.</summary>
    [Fact]
    public void A_saved_device_does_not_say_who_has_its_address_now()
    {
        Open().Record(Home, Subnet, [Nas()]);
        HostResult saved = Open().Get(Home, Subnet)!.ToHosts().Single();
        Assert.Equal(("00:11:32:11:22:33", null), (saved.MacAddress, saved.CurrentMacAddress));
        Assert.Equal("00:11:32:11:22:33", Nas().CurrentMacAddress);
    }

    /// <summary>An answer from the address does not say that it is the same device.</summary>
    [Fact]
    public void A_saved_device_found_again_is_known_once_identified()
    {
        Open().Record(Home, Subnet, [Nas()]);
        HostResult host = Open().Get(Home, Subnet)!.ToHosts().Single();

        host.FoundAgain(new HostResult(host.IpAddress, "ARP", now));
        Assert.Equal(("ARP", now, "nas", null), (host.Source, host.FoundAt, host.Hostname, host.CurrentMacAddress));

        host.ApplyDetail(new HostDetail(host.IpAddress, null, "aa:bb:cc:dd:ee:ff", null, null));
        Assert.Equal((null, "aa:bb:cc:dd:ee:ff"), (host.Hostname, host.CurrentMacAddress));
    }

    [Theory]
    [InlineData("192.168.1.0/24", true)]
    [InlineData("192.168.1.20/24", true)]
    [InlineData("192.168.1.0/25", false)] // not the network, but a part of it
    [InlineData("192.168.2.0/24", false)]
    [InlineData("10.0.0.0/16", false)] // would have to be confirmed
    [InlineData("", false)]
    public void Scans_unasked_only_where_the_computer_is(string subnet, bool may) => Assert.Equal(may,
        LocalNetwork.MayRescan(subnet, [new LocalSubnet("192.168.1.0/24", "Wi-Fi"), new LocalSubnet("10.0.0.0/16", "Ethernet")]));

    [Theory]
    [InlineData("")]
    [InlineData("{")]
    [InlineData("null")]
    [InlineData("[null]")]
    [InlineData("""[{"Network":"192.168.1.0/24 00:11:22:33:44:55","Subnet":"192.168.1.0/24","ScannedAt":"2027-01-01T11:00:00","Hosts":null}]""")]
    [InlineData("""[{"Network":"192.168.1.0/24 00:11:22:33:44:55","Subnet":"192.168.1.0/24","ScannedAt":"2027-01-01T11:00:00","Hosts":[null]}]""")]
    [InlineData("""[{"Network":"192.168.1.0/24 00:11:22:33:44:55","Subnet":"192.168.1.0/24","ScannedAt":"2027-01-01T11:00:00","Hosts":[{"IpAddress":"x"}]}]""")]
    public void A_damaged_file_is_an_empty_one(string content)
    {
        File.WriteAllText(FilePath, content);
        Assert.Null(Open().Get(Home, Subnet));

        Open().Record(Home, Subnet, [Nas()]);
        Assert.NotNull(Open().Get(Home, Subnet));
    }

    /// <summary>The cases in <c>protocol/networks.json</c>, which are for both apps.</summary>
    [Fact]
    public void Recognises_a_network_as_agreed()
    {
        using JsonDocument cases = JsonDocument.Parse(File.ReadAllText(Example("networks.json")));
        Assert.NotEqual(0, cases.RootElement.GetArrayLength());
        foreach (JsonElement c in cases.RootElement.EnumerateArray())
        {
            string? then = Id(c.GetProperty("scanned_on"));
            Open().Clear();
            Open().Record(then, Subnet, [Nas()]);
            bool isShown = Open().Get(Id(c.GetProperty("now_on")), Subnet) is not null;
            Assert.True(c.GetProperty("same_network").GetBoolean() == isShown, c.GetProperty("case").GetString());
        }
    }

    private static string? Id(JsonElement side) =>
        HostPlace.NetworkId(side.GetProperty("subnet").GetString()!, side.GetProperty("router_mac").GetString());

    private static string Example(string file, [CallerFilePath] string thisFile = "") =>
        Path.Combine(Path.GetDirectoryName(thisFile)!, "..", "..", "..", "..", "protocol", file);

    [Theory]
    [InlineData("192.168.1.7/24", "192.168.1.0/24", "192.168.1.1")]
    [InlineData(" 10.0.0.0/8 ", "10.0.0.0/8", "10.0.0.1")]
    [InlineData("192.168.1.10/31", "192.168.1.10/31", "192.168.1.10")]
    [InlineData("192.168.1.10/32", "192.168.1.10/32", "192.168.1.10")]
    [InlineData("nonsense", null, null)]
    [InlineData(null, null, null)]
    public void Reads_a_range(string? cidr, string? normalized, string? firstHost) =>
        Assert.Equal((normalized, firstHost), (NetworkValidation.NormalizeCidr(cidr), NetworkValidation.FirstHost(cidr)));

    [Theory]
    [InlineData(-5, "just now")]
    [InlineData(0.5, "just now")]
    [InlineData(1, "1 minute ago")]
    [InlineData(59.9, "59 minutes ago")]
    [InlineData(60, "1 hour ago")]
    [InlineData(23 * 60, "23 hours ago")]
    [InlineData(49 * 60, "2 days ago")]
    public void Says_how_old_it_is(double minutes, string text) => Assert.Equal(text, Age.Text(TimeSpan.FromMinutes(minutes)));
}
