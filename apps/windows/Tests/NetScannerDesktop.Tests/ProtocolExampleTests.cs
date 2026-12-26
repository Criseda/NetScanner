using System.IO;
using System.Linq;
using System.Runtime.CompilerServices;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

/// <summary>
/// The example scan the engine's own tests write and both apps read
/// (<c>protocol/README.md</c> at the top of the repository).
/// </summary>
public class ProtocolExampleTests
{
    private static string ExamplePath([CallerFilePath] string thisFile = "") =>
        Path.Combine(Path.GetDirectoryName(thisFile)!, "..", "..", "..", "..", "protocol", "discovery.ndjson");

    [Fact]
    public void Every_line_after_start_is_an_event_this_app_knows()
    {
        var parser = new EngineOutputParser(json: true, "TCP");
        // The app has no use for "start" and skips it.
        var events = File.ReadLines(ExamplePath())
            .Where(line => !line.Contains("\"type\":\"start\""))
            .Select(parser.Parse).ToList();

        Assert.NotEmpty(events);
        Assert.DoesNotContain(null, events);
        Assert.Equal(3, events.OfType<HostDetailEvent>().Count());
    }
}
