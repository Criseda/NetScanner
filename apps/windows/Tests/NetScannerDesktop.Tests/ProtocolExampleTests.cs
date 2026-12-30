using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

/// <summary>
/// The example output the engine's own tests write and both apps read
/// (<c>protocol/README.md</c> at the top of the repository).
/// </summary>
public class ProtocolExampleTests
{
    private static List<EngineEvent?> Events(string name, [CallerFilePath] string thisFile = "")
    {
        string path = Path.Combine(Path.GetDirectoryName(thisFile)!, "..", "..", "..", "..", "protocol", name + ".ndjson");
        var parser = new EngineOutputParser(json: true, "TCP");
        // The app has no use for "start" and skips it.
        return File.ReadLines(path).Where(line => !line.Contains("\"type\":\"start\"")).Select(parser.Parse).ToList();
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
                ("192.168.1.1", "gateway", "00:50:56:a1:b2:c3", "Example Networks"),
                ("192.168.1.10", "nas-storage", "00:11:32:11:22:33", "Synology Incorporated"),
                ("192.168.1.25", null, null, null),
            ],
            events.OfType<HostDetailEvent>().Select(e => (e.Detail.IpAddress, e.Detail.Hostname, e.Detail.MacAddress, e.Detail.Vendor)));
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
        Assert.Equal([22, 4], found.Select(p => p.Port));
        Assert.Equal(("SSH", "ssh"), (found[0].Service, found[0].Iana));
        Assert.Equal([("ports", 512L, 1024L), ("ports", 1024L, 1024L)],
            events.OfType<ProgressEvent>().Select(e => (e.Progress.Phase, e.Progress.Done, e.Progress.Total)));
        Assert.Equal([4, 22], Assert.IsType<PortSummaryEvent>(events.Last()).OpenPorts);
    }

    [Fact]
    public void Reads_an_error()
    {
        var error = Assert.IsType<EngineErrorEvent>(Assert.Single(Events("error")));
        Assert.StartsWith("Invalid subnet '192.168.1.0/33'", error.Message);
    }
}
