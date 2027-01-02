using System;
using System.Linq;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class DiagnosticsTests
{
    [Fact]
    public void Leaves_out_names_and_addresses_but_not_which_is_which()
    {
        string text = Diagnostics.Redact("""
            ns -s 192.168.1.0/24 --json
            {"type":"start","mode":"subnet","cidr":"192.168.1.0/24","first":"192.168.1.0","last":"192.168.1.255"}
            {"type":"host","ip":"192.168.1.7","source":"tcp"}
            {"type":"host_detail","ip":"192.168.1.7","hostname":"Anna's \"old\" PC","mac":"00:11:32:AA:bb:cc","vendor":"Synology Incorporated","kind":"nas"}
            {"type":"host_detail","ip":"192.168.1.8","hostname":"ip-192-168-1-8","mac":"00-11-32-aa-bb-cd","vendor":null}
            {"type":"host_detail","ip":"192.168.1.9","hostname":null,"mac":"00:11:32:aa:bb:cc","vendor":null}
            """);

        Assert.Equal("""
            ns -s ip-1/24 --json
            {"type":"start","mode":"subnet","cidr":"ip-1/24","first":"ip-1","last":"ip-2"}
            {"type":"host","ip":"ip-3","source":"tcp"}
            {"type":"host_detail","ip":"ip-3","hostname":"name-1","mac":"mac-1","vendor":"Synology Incorporated","kind":"nas"}
            {"type":"host_detail","ip":"ip-4","hostname":"name-2","mac":"mac-2","vendor":null}
            {"type":"host_detail","ip":"ip-5","hostname":null,"mac":"mac-1","vendor":null}
            """, text);
    }

    [Theory]
    [InlineData("error: no route to 10.0.0.1.", "error: no route to ip-1.")]
    [InlineData("10.0.0.1:443", "ip-1:443")]
    [InlineData("Engine: ns v2.0.0", "Engine: ns v2.0.0")]
    [InlineData("Microsoft Windows 10.0.26300, X64", "Microsoft Windows 10.0.26300, X64")]
    public void Leaves_versions_and_ports(string text, string expected) => Assert.Equal(expected, Diagnostics.Redact(text));

    [Fact]
    public void Leaves_out_the_folder_of_the_user() => Assert.Equal(
        @"missing: %USERPROFILE%\AppData\ns.exe",
        Diagnostics.WithoutUserFolder(@"missing: C:\Users\anna\AppData\ns.exe", @"C:\Users\Anna"));

    [Fact]
    public void Reports_the_last_scan_and_its_error()
    {
        var log = new EngineLog();
        Diagnostics.ScanStarted(log);
        foreach (int i in Enumerable.Range(1, EngineLog.MaxLines + 2))
        {
            log.Append($"line {i}");
        }

        Diagnostics.Failed("It broke at 10.0.0.1");
        string[] lines = Diagnostics.Report("App 1", isPrivate: true).Split(Environment.NewLine);
        Assert.Equal(
            ["App 1", "", "Error: It broke at ip-1", "", "Output of the last scan:", "(2 earlier lines left out)", "line 3"],
            lines.Take(7));

        Diagnostics.ScanStarted(new EngineLog());
        Assert.DoesNotContain("It broke", Diagnostics.Report("App 1", isPrivate: false));
    }
}
