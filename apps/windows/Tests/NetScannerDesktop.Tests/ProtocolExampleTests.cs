using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

/// <summary>
/// The example output the engine's own tests write and both apps read
/// (<c>protocol/README.md</c> at the top of the repository).
/// </summary>
public class ProtocolExampleTests
{
    private static string Example(string file, [CallerFilePath] string thisFile = "") =>
        Path.Combine(Path.GetDirectoryName(thisFile)!, "..", "..", "..", "..", "protocol", file);

    private static List<EngineEvent?> Events(string name)
    {
        // The app has no use for "start" and skips it.
        return File.ReadLines(Example(name + ".ndjson")).Where(line => !line.Contains("\"type\":\"start\"")).Select(EngineOutputParser.Parse).ToList();
    }

    [Fact]
    public void Reads_a_discovery_scan()
    {
        var events = Events("discovery");

        Assert.DoesNotContain(null, events);
        Assert.Equal(
            [("192.168.1.1", "SSDP"), ("192.168.1.10", "TCP"), ("192.168.1.25", "ARP")],
            events.OfType<HostFoundEvent>().Select(e => (e.Host.IpAddress, e.Host.Source)));
        Assert.Equal(
            [
                ("192.168.1.1", "gateway", "00:50:56:a1:b2:c3", "Example Networks", "router"),
                ("192.168.1.10", "nas-storage", "00:11:32:11:22:33", "Synology Incorporated", "nas"),
                ("192.168.1.25", null, null, null, null),
            ],
            events.OfType<HostDetailEvent>().Select(e => (e.Detail.IpAddress, e.Detail.Hostname, e.Detail.MacAddress, e.Detail.Vendor, e.Detail.Kind)));
        Assert.Equal([("sweep", 120L, 254L), ("identify", 3L, 3L)],
            events.OfType<ProgressEvent>().Select(e => (e.Progress.Phase, e.Progress.Done, e.Progress.Total)));
        var summary = Assert.IsType<SubnetSummaryEvent>(events.Last()).Summary;
        Assert.Equal(3, summary.HostCount);
        Assert.Equal(1843, summary.Elapsed.TotalMilliseconds);
    }

    [Fact]
    public void Reads_a_port_scan()
    {
        var events = Events("ports");

        Assert.DoesNotContain(null, events);
        var found = events.OfType<PortFoundEvent>().Select(e => e.Result).ToList();
        Assert.Equal([22, 4, 443], found.Select(p => p.Port));
        Assert.Equal(("SSH", "ssh"), (found[0].Service, found[0].Iana));
        Assert.Equal([null, null, "https"], found.Select(p => p.Web));
        Assert.Equal([("ports", 512L, 1024L), ("ports", 1024L, 1024L)],
            events.OfType<ProgressEvent>().Select(e => (e.Progress.Phase, e.Progress.Done, e.Progress.Total)));
        Assert.Equal([4, 22, 443], Assert.IsType<PortSummaryEvent>(events.Last()).OpenPorts);
    }

    [Fact]
    public void Reads_a_port_scan_of_a_host_out_of_reach()
    {
        var events = Events("off-network");

        Assert.DoesNotContain(null, events);
        Assert.Equal(
            [new OffNetworkEvent("10.20.30.40", IsOffNetwork: true), new OffNetworkEvent("10.20.30.40", IsOffNetwork: false)],
            events.OfType<OffNetworkEvent>());
        Assert.Empty(Assert.IsType<PortSummaryEvent>(events.Last()).OpenPorts);
    }

    /// <summary>The files that Export writes, which are to be the same from both apps.</summary>
    [Fact]
    public void Exports_the_shared_columns()
    {
        List<PortResult> ports = Events("ports").OfType<PortFoundEvent>().Select(e => e.Result).OrderBy(p => p.Port).ToList();
        Assert.Equal(File.ReadAllText(Example("export/ports.csv")), PortResult.FormatCsv("192.168.1.10", ports));

        var events = Events("discovery");
        List<HostResult> hosts = events.OfType<HostFoundEvent>()
            .Select(e => new HostResult(e.Host.IpAddress, e.Host.Source, new DateTime(2026, 10, 1, 18, 30, 5)))
            .ToList();
        foreach (HostDetailEvent e in events.OfType<HostDetailEvent>())
        {
            hosts.Single(h => h.IpAddress == e.Detail.IpAddress).ApplyDetail(e.Detail);
        }

        hosts[1].OpenPorts = ports;
        Assert.Equal(File.ReadAllText(Example("export/hosts.csv")), HostResult.FormatCsv(hosts));
    }

    [Fact]
    public void Reads_an_error()
    {
        var error = Assert.IsType<EngineErrorEvent>(Assert.Single(Events("error")));
        Assert.StartsWith("Invalid subnet '192.168.1.0/33'", error.Message);
    }
}
