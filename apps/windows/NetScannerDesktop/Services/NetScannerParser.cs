using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using NetScannerDesktop.Models;

namespace NetScannerDesktop.Services;

/// <summary>Something the engine reported. Lines that are not events are log text only.</summary>
public abstract record EngineEvent;

public sealed record HostFoundEvent(HostResult Host) : EngineEvent;

public sealed record HostDetailEvent(HostDetail Detail) : EngineEvent;

/// <summary>One open port, with the names the engine has for it.</summary>
public sealed record PortFoundEvent(PortResult Result) : EngineEvent;

/// <summary>Closing recap of a port scan (empty list = "No open ports found").</summary>
public sealed record PortSummaryEvent(IReadOnlyList<int> OpenPorts) : EngineEvent;

public sealed record SubnetSummaryEvent(ScanSummary Summary) : EngineEvent;

public sealed record EngineErrorEvent(string Message) : EngineEvent;

/// <summary>
/// True when the host has answered nothing so far, and is not on a network of
/// this computer. False when it has answered after that.
/// </summary>
public sealed record OffNetworkEvent(string IpAddress, bool IsOffNetwork) : EngineEvent;

/// <summary>How far the current phase has got.</summary>
public sealed record ProgressEvent(ScanProgress Progress) : EngineEvent;

/// <summary>
/// Turns the lines of <c>ns --json</c> into <see cref="EngineEvent"/>s: one
/// object per line, described in <c>docs/README.md</c> at the top of the
/// repository. What the app has no use for is null, and only logged.
/// </summary>
public static class EngineOutputParser
{
    public static EngineEvent? Parse(string line)
    {
        // Engine errors can also come as text, on stderr.
        string trimmed = line.Trim();
        return trimmed.StartsWith("NetScanner:", StringComparison.Ordinal)
            ? new EngineErrorEvent(trimmed)
            : ParseJson(trimmed);
    }

    private static EngineEvent? ParseJson(string line)
    {
        if (!line.StartsWith('{'))
        {
            return null;
        }

        try
        {
            using JsonDocument doc = JsonDocument.Parse(line);
            JsonElement root = doc.RootElement;
            return Str(root, "type") switch
            {
                "host" when Str(root, "ip") is { } ip && NetworkValidation.IsValidIpv4(ip) =>
                    new HostFoundEvent(new HostResult(ip, SourceLabel(Str(root, "source")), DateTime.Now)),
                "host_detail" when Str(root, "ip") is { } ip =>
                    new HostDetailEvent(new HostDetail(ip, Str(root, "hostname"), Str(root, "mac"), Str(root, "vendor"), Str(root, "kind"))),
                "port" when root.TryGetProperty("port", out JsonElement p) && p.TryGetInt32(out int port) && IsPort(port) =>
                    new PortFoundEvent(new PortResult(port, Str(root, "service"), Str(root, "iana"),
                        Str(root, "description"), Str(root, "category"), HasServiceData: true, Web: Str(root, "web"))),
                "summary" when root.TryGetProperty("open_ports", out JsonElement ports) =>
                    new PortSummaryEvent(ports.EnumerateArray()
                        .Select(e => e.TryGetInt32(out int n) ? n : 0).Where(IsPort).Distinct().ToList()),
                "summary" when root.TryGetProperty("hosts", out JsonElement hosts) && hosts.TryGetInt32(out int count) =>
                    new SubnetSummaryEvent(JsonSummary(root, count)),
                "off_network" when Str(root, "ip") is { } ip => new OffNetworkEvent(ip, IsOffNetwork: true),
                "answered" when Str(root, "ip") is { } ip => new OffNetworkEvent(ip, IsOffNetwork: false),
                "progress" when Str(root, "phase") is { Length: > 0 } phase &&
                                root.TryGetProperty("done", out JsonElement d) && d.TryGetInt64(out long done) &&
                                root.TryGetProperty("total", out JsonElement t) && t.TryGetInt64(out long total) &&
                                total > 0 && done >= 0 =>
                    new ProgressEvent(new ScanProgress(phase, Math.Min(done, total), total)),
                "error" => new EngineErrorEvent(Str(root, "message") ?? "Engine error"),
                _ => null,
            };
        }
        catch (JsonException)
        {
            return null;
        }
    }

    private static string? Str(JsonElement root, string name) =>
        root.TryGetProperty(name, out JsonElement value) && value.ValueKind == JsonValueKind.String
            ? value.GetString()
            : null;

    private static ScanSummary JsonSummary(JsonElement root, int hostCount)
    {
        TimeSpan elapsed = root.TryGetProperty("elapsed_ms", out JsonElement ms) && ms.TryGetInt64(out long v)
            ? TimeSpan.FromMilliseconds(v)
            : TimeSpan.Zero;
        return new ScanSummary(hostCount, elapsed);
    }

    /// <summary>
    /// Display label for <c>host.source</c>. The engine may add sources, so
    /// an unknown one shows as its own name rather than being passed off as TCP.
    /// </summary>
    private static string SourceLabel(string? source) => source switch
    {
        null or "" or "tcp" => "TCP",
        "arp" => "ARP",
        "ping" => "Ping",
        "mdns" => "mDNS",
        "ssdp" => "SSDP",
        _ => source.ToUpperInvariant(),
    };

    private static bool IsPort(int port) => port is >= 1 and <= 65535;
}
