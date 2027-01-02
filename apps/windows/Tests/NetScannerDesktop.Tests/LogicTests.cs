using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.NetworkInformation;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class NetworkValidationTests
{
    [Theory]
    [InlineData("192.168.1.1", true)]
    [InlineData(" 10.0.0.1 ", true)]
    [InlineData("0.0.0.0", true)]
    [InlineData("255.255.255.255", true)]
    [InlineData("192.168.1", false)] // IPAddress.TryParse reads this as 192.168.0.1; ns rejects it
    [InlineData("0x7f.0.0.1", false)]
    [InlineData("1.2.3.4.5", false)]
    [InlineData("1.2.3.256", false)]
    [InlineData("1..3.4", false)]
    [InlineData("::1", false)]
    public void Ipv4_is_strict_dotted_quad(string text, bool valid) =>
        Assert.Equal(valid, NetworkValidation.IsValidIpv4(text));

    [Theory]
    [InlineData("192.168.1.0/24", 254)]
    [InlineData("10.0.0.0/16", 65534)]
    [InlineData("10.0.0.4/30", 2)]
    [InlineData("10.0.0.4/31", 2)]
    [InlineData("10.0.0.4/32", 1)]
    public void Usable_hosts_match_the_engine(string cidr, long expected)
    {
        Assert.True(NetworkValidation.TryParseCidr(cidr, out _));
        Assert.Equal(expected, NetworkValidation.CountUsableHosts(cidr));
    }

    [Theory]
    [InlineData("")]
    [InlineData("192.168.1.0")]
    [InlineData("192.168.1.0/33")]
    [InlineData("192.168.1/24")]
    [InlineData("300.1.1.1/24")]
    [InlineData("::1/64")]
    public void Invalid_cidrs_explain_why(string cidr)
    {
        Assert.False(NetworkValidation.TryParseCidr(cidr, out string error));
        Assert.NotEmpty(error);
    }

    [Theory]
    [InlineData("1-1024", 1, 1024)]
    [InlineData(" 80 - 443 ", 80, 443)]
    [InlineData("1024-1", 1, 1024)]
    [InlineData("22-22", 22, 22)]
    [InlineData(" 80 ", 80, 80)]
    public void Port_ranges_normalise(string text, int start, int end)
    {
        Assert.True(NetworkValidation.TryParsePortRange(text, out int s, out int e, out _));
        Assert.Equal((start, end), (s, e));
    }

    [Theory]
    [InlineData(80, 80, "80")]
    [InlineData(1, 1024, "1-1024")]
    public void Port_ranges_are_written_as_people_do(int start, int end, string text) =>
        Assert.Equal(text, NetworkValidation.FormatPortRange(start, end));

    [Theory]
    [InlineData("0-10")]
    [InlineData("1-65536")]
    [InlineData("0")]
    [InlineData("80-")]
    [InlineData("-80")]
    [InlineData("a-b")]
    [InlineData("1-2-3")]
    public void Invalid_port_ranges(string text) =>
        Assert.False(NetworkValidation.TryParsePortRange(text, out _, out _, out _));

    [Theory]
    [InlineData("", true, null)]
    [InlineData("250", true, 250)]
    [InlineData("0", false, null)]
    [InlineData("60001", false, null)]
    [InlineData("fast", false, null)]
    public void Timeouts(string text, bool ok, int? expected)
    {
        Assert.Equal(ok, NetworkValidation.TryParseTimeout(text, out int? value, out _));
        Assert.Equal(expected, value);
    }
}

public class FilteredSortedViewTests
{
    private static readonly IComparer<int> Ascending = Comparer<int>.Default;

    [Fact]
    public void Streamed_items_land_in_sorted_position()
    {
        var view = new FilteredSortedView<int>(Ascending);
        foreach (int n in new[] { 5, 1, 4, 2, 3 })
        {
            view.Add(n);
        }

        Assert.Equal([1, 2, 3, 4, 5], view.View);
        Assert.Equal([5, 1, 4, 2, 3], view.Source);
    }

    [Fact]
    public void Each_add_is_a_single_insert()
    {
        var view = new FilteredSortedView<int>(Ascending);
        view.Add(10);
        var changes = new List<System.Collections.Specialized.NotifyCollectionChangedAction>();
        view.View.CollectionChanged += (_, e) => changes.Add(e.Action);

        view.Add(5);

        Assert.Equal([System.Collections.Specialized.NotifyCollectionChangedAction.Add], changes);
    }

    [Fact]
    public void Equal_items_keep_arrival_order()
    {
        var byLength = Comparer<string>.Create((a, b) => a.Length.CompareTo(b.Length));
        var view = new FilteredSortedView<string>(byLength);
        foreach (string s in new[] { "bb", "a", "cc", "dd" })
        {
            view.Add(s);
        }

        Assert.Equal(["a", "bb", "cc", "dd"], view.View);

        view.Refresh();
        Assert.Equal(["a", "bb", "cc", "dd"], view.View);
    }

    [Fact]
    public void Filter_hides_existing_and_new_items()
    {
        var view = new FilteredSortedView<int>(Ascending);
        view.Add(1);
        view.Add(2);
        view.SetFilter(n => n % 2 == 0);
        view.Add(3);
        view.Add(4);

        Assert.Equal([2, 4], view.View);
        Assert.Equal(4, view.Source.Count);
    }

    [Fact]
    public void Comparer_change_reorders()
    {
        var view = new FilteredSortedView<int>(Ascending);
        view.Add(1);
        view.Add(3);
        view.Add(2);
        view.SetComparer(Comparer<int>.Create((a, b) => b.CompareTo(a)));

        Assert.Equal([3, 2, 1], view.View);
    }

    private sealed class Row(int order)
    {
        public int Order = order;
    }

    /// <summary>Every change to the list costs it the selection or the scroll position.</summary>
    [Fact]
    public void An_update_moves_only_what_has_to_move()
    {
        var view = new FilteredSortedView<Row>(Comparer<Row>.Create((a, b) => a.Order.CompareTo(b.Order)));
        Row one = new(10), two = new(20), three = new(30);
        foreach (Row row in new[] { one, two, three })
        {
            view.Add(row);
        }

        int changes = 0;
        view.View.CollectionChanged += (_, _) => changes++;

        two.Order = 25;
        view.Update(two);
        view.Refresh();
        Assert.Equal(0, changes);

        one.Order = 27;
        view.Update(one);
        Assert.Equal([two, one, three], view.View);
        Assert.Equal(2, changes); // out and in again

        view.SetFilter(r => r.Order < 30);
        Assert.Equal([two, one], view.View);
        three.Order = 5;
        view.Update(three);
        Assert.Equal([three, two, one], view.View);
        two.Order = 99;
        view.Update(two);
        Assert.Equal([three, one], view.View);

        view.Remove(three);
        Assert.Equal([one], view.View);
        Assert.Equal([one, two], view.Source);
    }

    [Fact]
    public void Clear_empties_both()
    {
        var view = new FilteredSortedView<int>(Ascending);
        view.Add(1);
        view.Clear();

        Assert.Empty(view.View);
        Assert.Empty(view.Source);
    }
}

public class CsvTests
{
    [Fact]
    public void Quotes_fields_that_need_it()
    {
        string csv = Csv.Format([["192.168.1.1", "VMware, Inc.", "say \"hi\""]], ["ip", "vendor", "note"]);
        Assert.Equal("ip,vendor,note\r\n192.168.1.1,\"VMware, Inc.\",\"say \"\"hi\"\"\"\r\n", csv);
    }

    [Theory]
    [InlineData("=HYPERLINK(\"x\")", "\"'=HYPERLINK(\"\"x\"\")\"")]
    [InlineData("+cmd", "'+cmd")]
    [InlineData("@SUM(A1)", "'@SUM(A1)")]
    public void Neutralises_spreadsheet_formulas(string field, string expected) =>
        Assert.Equal($"h\r\n{expected}\r\n", Csv.Format([[field]], ["h"]));

    [Fact]
    public void Neutralises_formulas_in_copied_rows_and_columns()
    {
        Assert.Equal(
            string.Join(Environment.NewLine, "A\tB", "'=1+1\ttwo lines and cells"),
            TextTable.Format(["A", "B"], [["=1+1", "two\nlines\tand cells"]]));
        Assert.Equal(
            string.Join(Environment.NewLine, "nas", "'-1", "'@x y"),
            TextTable.Column(["nas", "-1", "@x\r\ny"]));
        // A spreadsheet takes a quote in front as the start of a quoted cell.
        Assert.Equal(
            string.Join(Environment.NewLine, "A\tB", "'\"=1+1\"\t'\"Bob", "19\" rack\t"),
            TextTable.Format(["A", "B"], [["\"=1+1\"", "\"Bob"], ["19\" rack", ""]]));
    }
}

public class HostResultTests
{
    [Fact]
    public void Name_replaces_ip_as_the_display_name_once_known()
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        Assert.Equal("192.168.1.10", host.DisplayName);
        Assert.Equal("", host.DetailsLine);

        host.ApplyDetail(new HostDetail("192.168.1.10", "nas", "00:11:32:11:22:33", "Synology Incorporated"));

        Assert.Equal("nas", host.DisplayName);
        Assert.Equal("nas · Synology Incorporated · 00:11:32:11:22:33", host.DetailsLine);
    }

    [Fact]
    public void Ports_column_distinguishes_never_scanned_from_none_open()
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        Assert.False(host.HasScannedPorts);
        Assert.Equal("", host.PortsSummary);
        Assert.Equal(-1, host.OpenPortCount);
        Assert.Equal("Scan ports", host.PortsButtonText);

        host.OpenPorts = [];
        Assert.Equal("None open", host.PortsSummary);
        Assert.Equal("View ports", host.PortsButtonText);

        host.OpenPorts = [new PortResult(443, "HTTPS"), new PortResult(22, "SSH"), new PortResult(80, "HTTP"), new PortResult(8123, "Home Assistant")];
        Assert.Equal("22 SSH, 80 HTTP, 443 HTTPS, +1 more", host.PortsSummary);
        Assert.Equal("22 SSH, 80 HTTP, 443 HTTPS, 8123 Home Assistant", host.PortsDetail);
        Assert.Equal(4, host.OpenPortCount);
    }

    [Fact]
    public void Copy_all_details_lists_only_known_fields_in_column_order()
    {
        var host = new HostResult("192.168.1.10", "ARP", DateTime.Now);
        Assert.False(host.HasHostname || host.HasMacAddress || host.HasVendor || host.HasOpenPorts);
        Assert.Equal(
            $"IP address: 192.168.1.10{Environment.NewLine}Found via: ARP{Environment.NewLine}Found at: {host.FoundAtShort}",
            host.AllDetailsText);

        host.OpenPorts = [];
        Assert.False(host.HasOpenPorts);
        Assert.Contains("Open ports: None open", host.AllDetailsText);

        host.ApplyDetail(new HostDetail("192.168.1.10", "nas", "00:11:32:11:22:33", "Synology Incorporated"));
        host.OpenPorts = [new PortResult(80, "HTTP"), new PortResult(22, "SSH")];
        Assert.True(host.HasHostname && host.HasMacAddress && host.HasVendor && host.HasOpenPorts);
        Assert.Equal(string.Join(Environment.NewLine,
            "Name: nas",
            "IP address: 192.168.1.10",
            "Manufacturer: Synology Incorporated",
            "MAC address: 00:11:32:11:22:33",
            "Found via: ARP",
            "Open ports: 22 SSH, 80 HTTP",
            $"Found at: {host.FoundAtShort}"), host.AllDetailsText);
    }

    [Fact]
    public void Hosts_table_pastes_as_cells_and_leaves_unknowns_blank()
    {
        var nas = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        nas.ApplyDetail(new HostDetail("192.168.1.10", "nas", "00:11:32:11:22:33", "Synology", "nas"));
        nas.OpenPorts = [new PortResult(22, "SSH")];
        var quiet = new HostResult("192.168.1.2", "ARP", DateTime.Now);

        Assert.Equal(
            [
                "Name\tIP address\tManufacturer\tMAC address\tFound via\tOpen ports\tFound at\tKind\tStatus",
                $"nas\t192.168.1.10\tSynology\t00:11:32:11:22:33\tTCP\t22 SSH\t{nas.FoundAtShort}\tNetwork storage\t",
                $"\t192.168.1.2\t\t\tARP\t\t{quiet.FoundAtShort}\t\t",
            ],
            HostResult.FormatTable([nas, quiet]).Split(Environment.NewLine));
    }

    [Theory]
    [InlineData("192.168.1")]
    [InlineData("synology")]
    [InlineData("00:11:32")]
    [InlineData("tcp")]
    [InlineData("SSH")]
    [InlineData("8123")]
    public void Filter_matches_every_visible_field(string filter)
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        host.ApplyDetail(new HostDetail("192.168.1.10", "nas", "00:11:32:11:22:33", "Synology Incorporated"));
        host.OpenPorts = [new PortResult(22, "SSH"), new PortResult(80), new PortResult(443), new PortResult(8123)];

        Assert.True(host.Matches(filter));
        Assert.False(host.Matches("printer"));
    }
}

public class PortResultTests
{
    [Fact]
    public void Engine_names_fill_every_column()
    {
        var rdp = new PortResult(3389, "RDP", "ms-wbt-server", "Remote Desktop Protocol (Windows)", "remote", HasServiceData: true);

        Assert.Equal("RDP", rdp.ServiceText);
        Assert.True(rdp.IsIanaAssigned);
        Assert.False(rdp.ShowIanaUnassigned);
        Assert.Equal("Remote access", rdp.CategoryLabel);
        Assert.False(rdp.IsWebPort);
    }

    [Fact]
    public void Copied_details_skip_unknown_fields_and_repeated_descriptions()
    {
        var ssh = new PortResult(22, "SSH", "ssh", "The Secure Shell (SSH) Protocol", "remote", HasServiceData: true);
        Assert.Equal(string.Join(Environment.NewLine,
            "Host: 192.168.1.10",
            "Port: 22",
            "Service: SSH",
            "Category: Remote access",
            "IANA name: ssh",
            "Description: The Secure Shell (SSH) Protocol"), ssh.DetailsText("192.168.1.10"));

        var unknown = new PortResult(40000, HasServiceData: true);
        Assert.Equal($"Host: 192.168.1.10{Environment.NewLine}Port: 40000", unknown.DetailsText("192.168.1.10"));

        var http = new PortResult(80, "HTTP", "http", "HTTP", "web", HasServiceData: true);
        Assert.DoesNotContain("Description", http.DetailsText("h"));
    }

    [Fact]
    public void Ports_table_names_the_host_and_pastes_as_cells()
    {
        string[] lines = PortResult.FormatTable("192.168.1.10",
        [
            new PortResult(22, "SSH", "ssh", "The Secure Shell (SSH) Protocol", "remote", HasServiceData: true),
            new PortResult(8123, "Home Assistant", null, "Home Assistant web UI", "home", HasServiceData: true),
            new PortResult(40000, HasServiceData: true),
        ]).Split(Environment.NewLine);

        Assert.Equal(
        [
            "Open ports on 192.168.1.10",
            "Port\tService\tCategory\tIANA name\tDescription",
            "22\tSSH\tRemote access\tssh\tThe Secure Shell (SSH) Protocol",
            "8123\tHome Assistant\tSmart home\t\tHome Assistant web UI",
            "40000\t\t\t\t",
        ], lines);
    }

    [Fact]
    public void Common_use_ports_show_unassigned_iana()
    {
        var ha = new PortResult(8123, "Home Assistant", null, "Home Assistant web UI", "home", HasServiceData: true);

        Assert.False(ha.IsIanaAssigned);
        Assert.True(ha.ShowIanaUnassigned);
        Assert.Equal("Smart home", ha.CategoryLabel);
    }

    [Fact]
    public void Unknown_only_when_the_engine_looked()
    {
        var looked = new PortResult(40000, HasServiceData: true);
        Assert.Equal("Unknown", looked.ServiceText);
        Assert.True(looked.ShowServicePlaceholder);
        Assert.True(looked.ShowIanaUnassigned);

        // From the list at the end of a scan, with numbers only: leave the cells blank.
        var numberOnly = new PortResult(40000);
        Assert.Equal("", numberOnly.ServiceText);
        Assert.False(numberOnly.ShowServicePlaceholder);
        Assert.False(numberOnly.ShowIanaUnassigned);
        Assert.False(numberOnly.HasCategory);
    }

    [Theory]
    [InlineData(80, "HTTP", "http", "http")]
    [InlineData(443, "HTTPS", "https", "https")]
    [InlineData(8443, "HTTPS alt", "pcsync-https", "https")]
    [InlineData(5001, "Web app (HTTPS)", "commplex-link", "https")]
    [InlineData(8080, "HTTP alt", "http-alt", "http")]
    public void Web_ports_open_with_the_right_scheme(int port, string service, string iana, string scheme)
    {
        var p = new PortResult(port, service, iana, null, "web", HasServiceData: true);
        Assert.True(p.IsWebPort);
        Assert.Equal(scheme, p.WebScheme);
    }

    [Theory]
    [InlineData("rdp")]
    [InlineData("wbt")]
    [InlineData("remote access")]
    [InlineData("desktop")]
    [InlineData("338")]
    public void Filter_matches_number_names_description_and_category(string filter) =>
        Assert.True(new PortResult(3389, "RDP", "ms-wbt-server", "Remote Desktop Protocol", "remote", true).Matches(filter));

    [Fact]
    public void Description_is_blank_when_it_repeats_the_name()
    {
        Assert.Null(new PortResult(1824, "metrics-pas", "metrics-pas", "metrics-pas", null, true).DescriptionText);
        Assert.Equal("Remote Framebuffer", new PortResult(5900, "VNC", "rfb", "Remote Framebuffer", "remote", true).DescriptionText);
    }

    [Fact]
    public void Unknown_categories_are_capitalised_not_hidden() =>
        Assert.Equal("Gaming", PortResult.LabelFor("gaming"));
}

public class TableSortTests
{
    private sealed record Row(string Ip, string? Name, int? Count);

    private static readonly IComparer<Row> ByIp = Comparer<Row>.Create((a, b) => string.CompareOrdinal(a.Ip, b.Ip));

    private static readonly Row[] Rows =
    [
        new("10.0.0.3", "printer", 2),
        new("10.0.0.1", null, null),
        new("10.0.0.2", "Laptop", 5),
        new("10.0.0.4", null, 0),
    ];

    [Fact]
    public void Blank_names_sort_last_in_both_directions()
    {
        Assert.Equal(["10.0.0.2", "10.0.0.3", "10.0.0.1", "10.0.0.4"],
            Rows.Order(TableSort.ByText<Row>(r => r.Name, descending: false, ByIp)).Select(r => r.Ip));
        Assert.Equal(["10.0.0.3", "10.0.0.2", "10.0.0.1", "10.0.0.4"],
            Rows.Order(TableSort.ByText<Row>(r => r.Name, descending: true, ByIp)).Select(r => r.Ip));
    }

    [Fact]
    public void Missing_values_sort_last_in_both_directions()
    {
        Assert.Equal(["10.0.0.4", "10.0.0.3", "10.0.0.2", "10.0.0.1"],
            Rows.Order(TableSort.ByValue<Row, int>(r => r.Count, descending: false, ByIp)).Select(r => r.Ip));
        Assert.Equal(["10.0.0.2", "10.0.0.3", "10.0.0.4", "10.0.0.1"],
            Rows.Order(TableSort.ByValue<Row, int>(r => r.Count, descending: true, ByIp)).Select(r => r.Ip));
    }

    [Fact]
    public void Header_glyph_marks_only_the_sorted_column()
    {
        Assert.Equal("\uE70E", TableSort.Glyph("ip", "ip", descending: false));
        Assert.Equal("\uE70D", TableSort.Glyph("ip", "ip", descending: true));
        Assert.Equal("", TableSort.Glyph("name", "ip", descending: false));
    }

    [Fact]
    public void Header_says_how_the_table_is_sorted()
    {
        Assert.Equal("Sort by IP address", TableSort.Label("IP address", sorted: false, descending: true));
        Assert.Equal("Sorted by IP address, ascending", TableSort.Label("IP address", sorted: true, descending: false));
        Assert.Equal("Sorted by IP address, descending", TableSort.Label("IP address", sorted: true, descending: true));
    }
}

public class DeviceKindTests
{
    private static HostResult Host(string? kind, bool isThisPc = false)
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now) { IsThisPc = isThisPc };
        host.ApplyDetail(new HostDetail("192.168.1.10", null, null, null, kind));
        return host;
    }

    [Theory]
    [InlineData("router", "Router")]
    [InlineData("tv", "TV")]
    [InlineData("speaker", "Speaker")]
    [InlineData("console", "Game console")]
    [InlineData("camera", "Camera")]
    [InlineData("nas", "Network storage")]
    [InlineData("computer", "Computer")]
    [InlineData("tablet", "Tablet")]
    [InlineData("phone", "Phone")]
    [InlineData("printer", "Printer")]
    [InlineData("home", "Smart home")]
    public void Every_kind_has_its_word_and_its_own_icon(string kind, string label)
    {
        HostResult host = Host(kind);
        Assert.Equal(label, host.KindLabel);
        Assert.NotEqual(DeviceKind.GlyphFor(null), host.KindGlyph);
        Assert.True(host.ShowKindIcon);
        Assert.True(host.Matches(label.ToLowerInvariant()));
        Assert.Contains(label, host.ToString());
        Assert.Contains($"Kind: {label}", host.AllDetailsText);
    }

    [Fact]
    public void A_kind_this_build_does_not_know_shows_its_name()
    {
        HostResult host = Host("doorbell");
        Assert.Equal("Doorbell", host.KindLabel);
        Assert.Equal(DeviceKind.GlyphFor(null), host.KindGlyph);
        Assert.True(host.Matches("doorbell"));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    public void Without_a_kind_only_the_icon_says_so(string? kind)
    {
        HostResult host = Host(kind);
        Assert.Equal("Unknown device", host.KindLabel);
        Assert.True(host.ShowUnknownIcon);
        Assert.False(host.ShowKindIcon);
        Assert.True(host.Matches("unknown device")); // what its name says
        Assert.DoesNotContain("Unknown", host.ToString());
        Assert.DoesNotContain("Kind", host.AllDetailsText);
    }

    [Fact]
    public void This_pc_has_its_own_mark()
    {
        HostResult host = Host("computer", isThisPc: true);
        Assert.Equal("This PC", host.KindLabel);
        Assert.NotEqual(Host("computer").KindGlyph, host.KindGlyph);
        Assert.False(host.ShowKindIcon);
        Assert.False(host.ShowUnknownIcon);
        Assert.True(host.Matches("this pc"));
        Assert.True(host.Matches("computer")); // what the engine takes it for
    }

    [Fact]
    public void This_pc_is_known_by_all_its_addresses()
    {
        NetworkSnapshot networks = NetworkSnapshot.Read();
        Assert.All(LocalNetwork.OwnAddresses(NetworkInterface.GetAllNetworkInterfaces()), ip => Assert.True(networks.IsThisPc(ip)));
        Assert.All(LocalNetwork.Attachments(NetworkInterface.GetAllNetworkInterfaces()), a => Assert.True(networks.IsThisPc(a.Address)));
        Assert.True(networks.IsThisPc("127.0.0.9"));
        Assert.False(networks.IsThisPc("192.0.2.1")); // TEST-NET-1, for documentation only
    }
}

public class HostDetailsTests
{
    [Fact]
    public void The_heading_is_the_name_in_the_table()
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        Assert.Equal(host.NameWithoutHostname, host.DetailsTitle);
        Assert.Null(host.KnownKind);

        var changed = new List<string?>();
        host.PropertyChanged += (_, e) => changed.Add(e.PropertyName);
        host.ApplyDetail(new HostDetail("192.168.1.10", "nas", null, null, "nas"));
        Assert.Equal(("nas", "Network storage"), (host.DetailsTitle, host.KnownKind));
        Assert.Contains(nameof(HostResult.DetailsTitle), changed);
        Assert.Contains(nameof(HostResult.KnownKind), changed);
    }

    [Fact]
    public void Ports_say_what_was_scanned()
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        Assert.Equal("Not scanned yet.", host.PortsNote);

        host.ScannedRange = "1-1024";
        host.OpenPorts = [];
        Assert.Equal("None found. Scanned: 1-1024", host.PortsNote);

        host.OpenPorts = [new PortResult(22, "SSH")];
        Assert.Equal("Scanned: 1-1024", host.PortsNote);
    }
}

public class WindowPlacementTests
{
    private static readonly ScreenArea Monitor = new(0, 0, 2560, 1380);

    [Theory]
    [InlineData(120, 80, 1280, 800, 120, 80, 1280, 800)] // as it was
    [InlineData(-8, 0, 1280, 1388, -8, 0, 1280, 1388)] // at the edge, with its borders outside
    [InlineData(3000, 200, 1280, 800, 1288, 200, 1280, 800)] // its monitor at the right is gone
    [InlineData(-2000, -900, 1280, 800, -8, 0, 1280, 800)] // or the one at the left
    [InlineData(100, 1300, 1280, 800, 100, 588, 1280, 800)] // the title bar was almost out of reach
    [InlineData(0, 0, 5000, 3000, -8, 0, 2576, 1388)] // from a larger monitor
    public void Opens_where_it_was_and_fully_on_the_monitor(
        int x, int y, int width, int height, int atX, int atY, int atWidth, int atHeight) =>
        Assert.Equal(new ScreenArea(atX, atY, atWidth, atHeight), new WindowPlacement(x, y, width, height, 96, false).FitTo(Monitor, 96));

    [Fact]
    public void Holds_as_much_after_the_scaling_changes() =>
        Assert.Equal(new ScreenArea(100, 80, 1920, 1200), new WindowPlacement(100, 80, 1280, 800, 96, false).FitTo(Monitor, 144));

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Is_read_back_as_saved(bool isMaximized)
    {
        var placement = new WindowPlacement(-1200, 80, 1280, 800, 120, isMaximized);
        Assert.Equal(placement, WindowPlacement.Parse(placement.ToString()));
    }

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("1,2,3,4,0,normal")]
    [InlineData("1,2,x,4,96,normal")]
    [InlineData("1,2,0,4,96,normal")]
    [InlineData("1,2,2000000000,4,96,normal")]
    public void Unusable_settings_count_as_none(string? text) => Assert.Null(WindowPlacement.Parse(text));
}

public class WebPageTests
{
    [Fact]
    public void A_port_scan_decides_what_can_be_opened()
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        Assert.True(host.HasBrowserEntry); // worth a try
        Assert.False(host.HasWebPages);

        host.OpenPorts =
        [
            new PortResult(8443, "HTTPS Alt", Category: "web"), new PortResult(22, "SSH", Category: "remote"),
            new PortResult(8080, "HTTP Proxy", Category: "web"),
        ];
        Assert.True(host.HasBrowserEntry);
        Assert.Equal(["http://192.168.1.10:8080", "https://192.168.1.10:8443"], host.WebPages);

        host.OpenPorts = [new PortResult(22, "SSH", Category: "remote")];
        host.ScannedRange = "1-1024";
        Assert.False(host.HasBrowserEntry);

        host.ScannedRange = "22"; // says nothing about port 80
        Assert.True(host.MayHaveWebPage);
        Assert.True(host.HasBrowserEntry);
    }

    [Theory]
    [InlineData(80, "HTTP", "web", true, null)]
    [InlineData(443, "HTTPS", "web", true, null)]
    [InlineData(8443, "HTTPS alt", "web", true, "http")]
    [InlineData(10000, "Webmin / NDMP", "web", true, "https")]
    [InlineData(8123, "Home Assistant", "home", false, null)]
    [InlineData(22, "SSH", "remote", false, null)]
    [InlineData(40000, null, null, false, null)]
    [InlineData(8123, "Home Assistant", "home", true, "https", "http")]
    [InlineData(10000, "Webmin / NDMP", "web", true, "http", "https")]
    [InlineData(8172, "IIS remote admin", "web", true, "http", "https")]
    [InlineData(80, "HTTP", "web", true, null, "http")]
    [InlineData(443, "HTTPS", "web", true, null, "https")]
    [InlineData(8080, "HTTP alt", "web", true, "https", "from a later engine")]
    public void A_port_can_be_opened_when_it_is_for_the_web(int port, string? service, string? category, bool web, string? other, string? fromEngine = null)
    {
        var result = new PortResult(port, service, Category: category, Web: fromEngine);
        Assert.Equal((web, other), (result.IsWebPort, result.OtherWebScheme));
        Assert.Equal((other == "http", other == "https"), (result.MayUseHttp, result.MayUseHttps));
    }
}

public class HostSuggestionTests
{
    private static HostResult Found(string ip, string? hostname = null, string? vendor = null)
    {
        var host = new HostResult(ip, "TCP", DateTime.Now);
        host.ApplyDetail(new HostDetail(ip, hostname, null, vendor));
        return host;
    }

    private static string[] List(string filter) => HostSuggestion.For(
        [Found("192.168.1.20", "nas"), Found("192.168.1.3", vendor: "Espressif Inc.")],
        ["10.0.0.5", "192.168.1.20"], filter).Select(s => s.ToString()).ToArray();

    [Fact]
    public void Devices_come_first_by_address_then_recent_hosts_once() =>
        Assert.Equal(["192.168.1.3, Espressif device", "192.168.1.20, nas", "10.0.0.5, Recent"], List(""));

    [Theory]
    [InlineData("NAS", "192.168.1.20, nas")]
    [InlineData(" 10.0", "10.0.0.5, Recent")]
    public void Typing_finds_a_host_by_name_or_address(string filter, string only) =>
        Assert.Equal([only], List(filter));
}

public class DeviceNameTests
{
    [Theory]
    [InlineData("Espressif Inc.", "Espressif device")]
    [InlineData("Apple, Inc.", "Apple device")]
    [InlineData("Intel Corporate", "Intel device")]
    [InlineData("Philips Lighting BV", "Philips Lighting device")]
    [InlineData("Sagemcom Broadband SAS", "Sagemcom Broadband device")]
    [InlineData("Samsung Electronics Co.,Ltd", "Samsung Electronics device")]
    [InlineData("Xiaomi Communications Co Ltd", "Xiaomi Communications device")]
    [InlineData("Salcomp (Shenzhen) CO., LTD.", "Salcomp device")]
    [InlineData("Nokia Danmark A/S", "Nokia Danmark device")]
    [InlineData("LG Electronics", "LG Electronics device")]
    [InlineData("Matrix Comsec Private Limited", "Matrix Comsec device")]
    [InlineData("Huawei Device Co., Ltd.", "Huawei Device")]
    [InlineData("Company", "Company device")]
    [InlineData("(unnamed)", "(unnamed) device")]
    [InlineData("Private", "Unknown device")]
    [InlineData(" ", "Unknown device")]
    [InlineData(null, "Unknown device")]
    public void A_device_without_a_hostname_is_named_after_its_manufacturer(string? vendor, string name) =>
        Assert.Equal(name, DeviceName.WithoutHostname(vendor, DeviceKind.Unknown));

    [Fact]
    public void Without_a_manufacturer_the_kind_is_its_name()
    {
        // As a phone that hides its MAC address.
        var phone = new HostResult("192.168.1.10", "mDNS", DateTime.Now);
        phone.ApplyDetail(new HostDetail("192.168.1.10", null, null, null, "phone"));
        Assert.Equal("Phone", phone.NameWithoutHostname);
        Assert.False(phone.Matches("unknown"));

        Assert.Equal("This PC", new HostResult("192.168.1.11", "TCP", DateTime.Now) { IsThisPc = true }.NameWithoutHostname);
    }

    [Fact]
    public void It_is_shown_and_found_but_never_taken_for_the_hostname()
    {
        var host = new HostResult("192.168.1.10", "ARP", DateTime.Now);
        host.ApplyDetail(new HostDetail("192.168.1.10", null, null, "Espressif Inc."));
        Assert.True(host.HasNoHostname);
        Assert.False(host.HasHostname); // greys out Copy > Name
        Assert.Null(host.Hostname);
        Assert.True(host.Matches("espressif device"));
        Assert.DoesNotContain("Espressif device", host.AllDetailsText);

        host.ApplyDetail(new HostDetail("192.168.1.10", "lamp", null, "Espressif Inc."));
        Assert.False(host.HasNoHostname);
        Assert.False(host.Matches("espressif device"));
    }
}

/// <summary>A ListView names each row after its item, for screen readers.</summary>
public class RowNameTests
{
    [Fact]
    public void A_host_row_reads_what_it_shows()
    {
        var host = new HostResult("192.168.1.10", "TCP", DateTime.Now);
        string found = $"found via TCP at {host.FoundAtShort}";
        Assert.Equal($"192.168.1.10, {found}", host.ToString());
        Assert.Equal("Scan ports of 192.168.1.10", host.PortsButtonLabel);

        host.ApplyDetail(new HostDetail("192.168.1.10", "nas-storage", "00:11:32:11:22:33", "Synology Incorporated"));
        host.OpenPorts = [new PortResult(22, "SSH"), new PortResult(80, "HTTP")];
        Assert.Equal(
            $"nas-storage, 192.168.1.10, Synology Incorporated, open ports: 22 SSH, 80 HTTP, {found}, MAC address 00:11:32:11:22:33",
            host.ToString());
        Assert.Equal("View ports of nas-storage", host.PortsButtonLabel);

        host.OpenPorts = [];
        Assert.Contains("Synology Incorporated, no open ports, found via", host.ToString());
    }

    [Fact]
    public void A_port_row_reads_what_it_shows()
    {
        Assert.Equal("Port 22, SSH, Remote access, IANA name ssh, Secure Shell",
            new PortResult(22, "SSH", "ssh", "Secure Shell", "remote", HasServiceData: true).ToString());
        Assert.Equal("Port 40000, unknown service, not assigned by IANA", new PortResult(40000, HasServiceData: true).ToString());
        Assert.Equal("Port 4", new PortResult(4).ToString()); // from the list at the end of a scan
    }
}
