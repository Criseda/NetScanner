using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public sealed class NetScannerServiceTests : IDisposable
{
    private readonly string folder = Directory.CreateTempSubdirectory("netscanner-tests").FullName;

    public void Dispose() => Directory.Delete(folder, recursive: true);

    [Fact]
    public async Task A_missing_engine_is_an_error_that_says_so()
    {
        string path = Path.Combine(folder, "ns.exe");
        var service = new NetScannerService(path);

        foreach (Func<Task> use in new Func<Task>[]
        {
            () => service.GetVersionAsync(CancellationToken.None),
            () => service.ScanSubnetAsync("127.0.0.1/32", new SubnetScanOptions(false, false), null, null, null, CancellationToken.None),
            () => service.ScanPortsAsync("127.0.0.1", 1, 1, null, null, CancellationToken.None),
        })
        {
            var error = await Assert.ThrowsAsync<FileNotFoundException>(use);
            Assert.StartsWith("The scan engine is missing from the app.", error.Message);
            Assert.Contains(path, error.Message);
        }
    }

    [Fact]
    public async Task An_engine_that_cannot_start_is_an_error_that_says_so()
    {
        string path = Path.Combine(folder, "ns.exe");
        File.WriteAllText(path, "not a program");

        var error = await Assert.ThrowsAsync<InvalidOperationException>(
            () => new NetScannerService(path).GetVersionAsync(CancellationToken.None));
        Assert.StartsWith("The scan engine could not be started.", error.Message);
    }
}
