using System;
using System.Collections.Generic;
using System.Linq;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class EngineOutputParserTests
{
    private static List<EngineEvent> ParseAll(string output) =>
        output.Split('\n').Select(EngineOutputParser.Parse).OfType<EngineEvent>().ToList();

    [Fact]
    public void Subnet_scan_events()
    {
        // Captured from ns with --json: `ns -s 127.0.0.1/32 --resolve --json`, plus an ARP host.
        var events = ParseAll("""
            {"type":"start","mode":"subnet","cidr":"127.0.0.1/32","first":"127.0.0.1","last":"127.0.0.1"}
            {"type":"host","ip":"127.0.0.1","source":"tcp"}
            {"type":"host","ip":"127.0.0.2","source":"arp"}
            {"type":"host","ip":"127.0.0.3","source":"ping"}
            {"type":"host_detail","ip":"127.0.0.1","hostname":"kubernetes","mac":null,"vendor":null}
            {"type":"summary","hosts":3,"elapsed_ms":2094}
            """);

        Assert.Equal(["TCP", "ARP", "Ping"], events.OfType<HostFoundEvent>().Select(e => e.Host.Source));
        Assert.Equal(new HostDetail("127.0.0.1", "kubernetes", null, null), Assert.Single(events.OfType<HostDetailEvent>()).Detail);

        var summary = Assert.Single(events.OfType<SubnetSummaryEvent>()).Summary;
        Assert.Equal(3, summary.HostCount);
        Assert.Equal(TimeSpan.FromMilliseconds(2094), summary.Elapsed);
    }

    [Fact]
    public void Multicast_and_unknown_sources_keep_their_own_label()
    {
        // The engine docs say more sources may follow.
        var events = ParseAll("""
            {"type":"host","ip":"192.168.1.20","source":"mdns"}
            {"type":"host","ip":"192.168.1.21","source":"ssdp"}
            {"type":"host","ip":"192.168.1.22","source":"llmnr"}
            {"type":"host","ip":"192.168.1.23"}
            """);

        Assert.Equal(["mDNS", "SSDP", "LLMNR", "TCP"], events.OfType<HostFoundEvent>().Select(e => e.Host.Source));
    }

    [Fact]
    public void Progress_events_carry_phase_and_counts()
    {
        // Done is capped at total.
        var events = ParseAll("""
            {"type":"progress","phase":"sweep","done":120,"total":254}
            {"type":"progress","phase":"identify","done":3,"total":9}
            {"type":"progress","phase":"ports","done":2000,"total":1024}
            {"type":"progress","phase":"sweep","done":1,"total":0}
            {"type":"progress","done":1,"total":2}
            {"type":"progress","phase":"sweep","done":-1,"total":2}
            """);

        Assert.Equal(
            [new ScanProgress("sweep", 120, 254), new ScanProgress("identify", 3, 9), new ScanProgress("ports", 1024, 1024)],
            events.OfType<ProgressEvent>().Select(e => e.Progress));
    }

    [Fact]
    public void Progress_text_and_time_left()
    {
        var sweep = new ScanProgress(ScanProgress.SweepPhase, 120, 254);
        Assert.Equal("47%", sweep.Text);
        Assert.Equal(100.0 * 120 / 254, sweep.Percent, precision: 6);
        Assert.Equal("3 of 9", new ScanProgress(ScanProgress.IdentifyPhase, 3, 9).Text);
        Assert.Equal("99%", new ScanProgress(ScanProgress.PortsPhase, 999, 1000).Text);

        var ports = new ScanProgress(ScanProgress.PortsPhase, 250, 1000);
        Assert.Equal(TimeSpan.FromSeconds(9), ports.Remaining(TimeSpan.FromSeconds(3)));
        Assert.Null(ports.Remaining(TimeSpan.FromSeconds(1)));
        Assert.Null(new ScanProgress(ScanProgress.PortsPhase, 10, 1000).Remaining(TimeSpan.FromSeconds(5)));
        Assert.Null(new ScanProgress(ScanProgress.PortsPhase, 1000, 1000).Remaining(TimeSpan.FromSeconds(5)));
    }

    [Fact]
    public void Escaped_strings_are_decoded()
    {
        var detail = Assert.Single(ParseAll(
            """{"type":"host_detail","ip":"10.0.0.2","hostname":"odd\"name\\x","mac":"aa:bb:cc:dd:ee:ff","vendor":"Société"}""")
            .OfType<HostDetailEvent>()).Detail;

        Assert.Equal("odd\"name\\x", detail.Hostname);
        Assert.Equal("Société", detail.Vendor);
    }

    [Fact]
    public void Port_scan_events()
    {
        var events = ParseAll("""
            {"type":"port","port":135}
            {"type":"summary","open_ports":[135,445],"elapsed_ms":515}
            """);

        Assert.Equal([135], events.OfType<PortFoundEvent>().Select(e => e.Result.Port));
        Assert.Equal([135, 445], Assert.Single(events.OfType<PortSummaryEvent>()).OpenPorts);
    }

    [Fact]
    public void Named_port_events()
    {
        // Captured from ns v1.4 `ns -p 127.0.0.1 130-450 --json`, plus a common-use and an unknown port.
        var ports = ParseAll("""
            {"type":"port","port":135,"service":"MS RPC","iana":"epmap","description":"Microsoft RPC endpoint mapper","category":"network"}
            {"type":"port","port":8123,"service":"Home Assistant","iana":null,"description":"Home Assistant web UI","category":"home"}
            {"type":"port","port":40000,"service":null,"iana":null,"description":null,"category":null}
            """).OfType<PortFoundEvent>().Select(e => e.Result).ToList();

        Assert.Equal(new PortResult(135, "MS RPC", "epmap", "Microsoft RPC endpoint mapper", "network", true), ports[0]);
        Assert.Equal(new PortResult(8123, "Home Assistant", null, "Home Assistant web UI", "home", true), ports[1]);
        Assert.Equal(new PortResult(40000, HasServiceData: true), ports[2]);
    }

    [Theory]
    [InlineData(""","web":"https" """, true, "https")]
    [InlineData(""","web":"http" """, true, "http")]
    [InlineData("", false, "http")]
    [InlineData(""","web":null""", false, "http")]
    [InlineData(""","web":"gopher" """, false, "http")]
    [InlineData(""","web":1""", false, "http")]
    public void The_engine_says_which_ports_have_a_web_page(string field, bool isWeb, string scheme)
    {
        string line = """{"type":"port","port":10000,"service":"Webmin","iana":"ndmp","description":null,"category":"network" """ + field + "}";
        PortResult port = Assert.Single(ParseAll(line).OfType<PortFoundEvent>()).Result;
        Assert.Equal((isWeb, scheme), (port.IsWebPort, port.WebScheme));
    }

    [Fact]
    public void Error_event() =>
        Assert.Equal("Invalid subnet 'x\"y' (use CIDR like 192.168.1.0/24)",
            Assert.Single(ParseAll("""{"type":"error","message":"Invalid subnet 'x\"y' (use CIDR like 192.168.1.0/24)"}""")
                .OfType<EngineErrorEvent>()).Message);

    [Theory]
    [InlineData("""{"type":"host","ip":"not-an-ip","source":"tcp"}""")]
    [InlineData("""{"type":"port","port":0}""")]
    [InlineData("""{"type":"mystery"}""")]
    [InlineData("""{"type":"host",""")]
    [InlineData("Host 10.0.0.1 is online")]
    [InlineData("")]
    [InlineData("arp table is empty: macOS hides it")]
    public void Unknown_or_malformed_lines_are_log_text(string line) =>
        Assert.Empty(ParseAll(line));

    [Fact]
    public void Text_errors_on_stderr_count() =>
        Assert.Single(ParseAll("NetScanner: Unknown option").OfType<EngineErrorEvent>());
}
