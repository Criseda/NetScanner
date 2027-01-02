using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using NetScannerDesktop.Models;

namespace NetScannerDesktop.Services;

/// <summary>What to ask <c>ns -s</c> for.</summary>
/// <param name="UsePing">ICMP ping sweep (<c>--ping</c>) instead of TCP + multicast + ARP.</param>
/// <param name="Resolve">Hostnames, MACs and vendors (<c>--resolve</c>).</param>
public sealed record SubnetScanOptions(bool UsePing, bool Resolve);

/// <summary>Outcome of <c>ns -s &lt;subnet&gt;</c>.</summary>
public sealed record SubnetScanResult(
    List<HostResult> Hosts,
    ScanSummary? Summary,
    string RawLog,
    TimeSpan Elapsed);

/// <summary>Outcome of <c>ns -p &lt;ip&gt; &lt;range&gt;</c>, ports ascending.</summary>
public sealed record PortScanResult(
    List<PortResult> OpenPorts,
    string RawLog,
    TimeSpan Elapsed);

public interface INetScannerService
{
    Task<string> GetVersionAsync(CancellationToken cancellationToken);

    Task<SubnetScanResult> ScanSubnetAsync(
        string cidr,
        SubnetScanOptions options,
        IProgress<HostResult>? hostFound,
        IProgress<HostDetail>? detailFound,
        IProgress<string>? logLine,
        CancellationToken cancellationToken,
        IProgress<ScanProgress>? scanProgress = null);

    /// <param name="offNetwork">Told true if the host stays silent and is on no network of this computer, and false if it then answers.</param>
    Task<PortScanResult> ScanPortsAsync(
        string ipAddress,
        int startPort,
        int endPort,
        IProgress<PortResult>? portFound,
        IProgress<string>? logLine,
        CancellationToken cancellationToken,
        int? timeoutMs = null,
        IProgress<ScanProgress>? scanProgress = null,
        IProgress<bool>? offNetwork = null);
}

/// <summary>
/// Runs the ns engine as a child process and streams its output.
/// The engine stays the single source of truth for scanning; this class
/// only launches it, turns lines into events via
/// <see cref="EngineOutputParser"/>, and supports cancellation.
/// </summary>
/// <param name="enginePath">Only for tests.</param>
public sealed class NetScannerService(string? enginePath = null) : INetScannerService
{
    /// <summary>
    /// The engine the app was shipped with (MSBuild Content / MSIX package).
    /// The app never runs another one, such as an <c>ns</c> on the PATH.
    /// </summary>
    private readonly string enginePath = enginePath ?? Path.Combine(AppContext.BaseDirectory, "Assets", "Tools", "ns.exe");

    public async Task<string> GetVersionAsync(CancellationToken cancellationToken)
    {
        var log = new StringBuilder();
        int exit = await RunEngineAsync(["--version"], line => log.AppendLine(line), line => log.AppendLine(line), cancellationToken);
        string version = log.ToString().Trim();
        if (exit != 0 || string.IsNullOrWhiteSpace(version))
        {
            throw new InvalidOperationException($"ns --version failed (exit {exit}): {TrimLogTail(log.ToString())}");
        }

        return version;
    }

    public async Task<SubnetScanResult> ScanSubnetAsync(
        string cidr,
        SubnetScanOptions options,
        IProgress<HostResult>? hostFound,
        IProgress<HostDetail>? detailFound,
        IProgress<string>? logLine,
        CancellationToken cancellationToken,
        IProgress<ScanProgress>? scanProgress = null)
    {
        var arguments = new List<string> { "-s", cidr, "--json" };
        if (options.UsePing)
        {
            arguments.Add("--ping");
        }

        if (options.Resolve)
        {
            arguments.Add("--resolve");
        }

        var rawLog = new StringBuilder();
        var hosts = new List<HostResult>();
        ScanSummary? summary = null;
        string? engineError = null;
        var started = Stopwatch.StartNew();

        void Handle(EngineEvent? e)
        {
            switch (e)
            {
                case HostFoundEvent found:
                    hosts.Add(found.Host);
                    hostFound?.Report(found.Host);
                    break;
                case HostDetailEvent detail:
                    detailFound?.Report(detail.Detail);
                    break;
                case SubnetSummaryEvent s:
                    summary ??= s.Summary;
                    break;
                case ProgressEvent p:
                    scanProgress?.Report(p.Progress);
                    break;
                case EngineErrorEvent error:
                    engineError ??= error.Message;
                    break;
            }
        }

        logLine?.Report($"ns {string.Join(' ', arguments)}");
        int exit = await RunEngineAsync(
            arguments,
            line => HandleStdout(line, rawLog, logLine, Handle),
            // For a bug report only; errors are still recognised by their prefix.
            line => { Append(rawLog, line); logLine?.Report(line); Handle(EngineOutputParser.Parse(line) as EngineErrorEvent); },
            cancellationToken);

        if (engineError is not null)
        {
            throw new InvalidOperationException(engineError);
        }

        if (exit != 0 && hosts.Count == 0 && summary is null)
        {
            throw new InvalidOperationException($"ns scan failed (exit {exit}): {TrimLogTail(rawLog.ToString())}");
        }

        return new SubnetScanResult(hosts, summary, rawLog.ToString(), started.Elapsed);
    }

    public async Task<PortScanResult> ScanPortsAsync(
        string ipAddress,
        int startPort,
        int endPort,
        IProgress<PortResult>? portFound,
        IProgress<string>? logLine,
        CancellationToken cancellationToken,
        int? timeoutMs = null,
        IProgress<ScanProgress>? scanProgress = null,
        IProgress<bool>? offNetwork = null)
    {
        var arguments = new List<string> { "-p", ipAddress, $"{startPort}-{endPort}", "--json" };
        if (timeoutMs.HasValue)
        {
            arguments.Add("--timeout");
            arguments.Add(timeoutMs.Value.ToString(System.Globalization.CultureInfo.InvariantCulture));
        }

        var rawLog = new StringBuilder();
        var openPorts = new Dictionary<int, PortResult>();
        bool finished = false;
        string? engineError = null;
        var started = Stopwatch.StartNew();

        void AddPort(PortResult port)
        {
            if (openPorts.TryAdd(port.Port, port))
            {
                portFound?.Report(port);
            }
        }

        void Handle(EngineEvent? e)
        {
            switch (e)
            {
                case PortFoundEvent found:
                    AddPort(found.Result);
                    break;
                case PortSummaryEvent recap:
                    // Numbers only; every port already streamed with its
                    // name, so this just fills gaps.
                    finished = true;
                    foreach (int port in recap.OpenPorts)
                    {
                        AddPort(new PortResult(port));
                    }

                    break;
                case OffNetworkEvent off:
                    offNetwork?.Report(off.IsOffNetwork);
                    break;
                case ProgressEvent p:
                    scanProgress?.Report(p.Progress);
                    break;
                case EngineErrorEvent error:
                    engineError ??= error.Message;
                    break;
            }
        }

        logLine?.Report($"ns {string.Join(' ', arguments)}");
        int exit = await RunEngineAsync(
            arguments,
            line => HandleStdout(line, rawLog, logLine, Handle),
            line => { Append(rawLog, line); logLine?.Report(line); Handle(EngineOutputParser.Parse(line) as EngineErrorEvent); },
            cancellationToken);

        if (engineError is not null)
        {
            throw new InvalidOperationException(engineError);
        }

        if (exit != 0 && openPorts.Count == 0 && !finished)
        {
            throw new InvalidOperationException($"ns scan failed (exit {exit}): {TrimLogTail(rawLog.ToString())}");
        }

        return new PortScanResult(
            openPorts.Values.OrderBy(p => p.Port).ToList(), rawLog.ToString(), started.Elapsed);
    }

    /// <summary>
    /// Parses one stdout line and logs it, except progress events: up to
    /// ~100 per phase would bury the results in the log, and the bar shows them.
    /// </summary>
    private static void HandleStdout(
        string line, StringBuilder rawLog, IProgress<string>? logLine, Action<EngineEvent?> handle)
    {
        EngineEvent? e = EngineOutputParser.Parse(line);
        if (e is not ProgressEvent)
        {
            Append(rawLog, line);
            logLine?.Report(line);
        }

        handle(e);
    }

    /// <summary>Adds a line to the log, which stdout and stderr write from their own threads.</summary>
    private static void Append(StringBuilder log, string line)
    {
        lock (log)
        {
            log.AppendLine(line);
        }
    }

    /// <summary>
    /// Starts ns with the given tokens and calls back for every output line.
    /// Cancelling kills the child process so scans stop immediately.
    /// Returns the process exit code.
    /// </summary>
    private async Task<int> RunEngineAsync(
        IReadOnlyList<string> arguments,
        Action<string> onStdoutLine,
        Action<string> onStderrLine,
        CancellationToken cancellationToken)
    {
        if (!File.Exists(enginePath))
        {
            throw new FileNotFoundException(
                $"The scan engine is missing from the app. Expected it at {enginePath}. Reinstall NetScanner.");
        }

        var startInfo = new ProcessStartInfo
        {
            FileName = enginePath,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            UseShellExecute = false,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8,
        };
        foreach (string token in arguments)
        {
            startInfo.ArgumentList.Add(token);
        }

        using var process = new Process { StartInfo = startInfo, EnableRaisingEvents = true };

        var stdoutDone = new TaskCompletionSource();
        var stderrDone = new TaskCompletionSource();

        process.OutputDataReceived += (_, args) =>
        {
            if (args.Data is null)
            {
                stdoutDone.TrySetResult();
            }
            else
            {
                onStdoutLine(args.Data);
            }
        };
        process.ErrorDataReceived += (_, args) =>
        {
            if (args.Data is null)
            {
                stderrDone.TrySetResult();
            }
            else
            {
                onStderrLine(args.Data);
            }
        };

        try
        {
            // Not on the thread of the window: a virus scanner can look at the
            // engine first, and Windows only returns after that.
            if (!await Task.Run(process.Start, cancellationToken))
            {
                throw new InvalidOperationException("The scan engine could not be started.");
            }
        }
        catch (System.ComponentModel.Win32Exception ex)
        {
            throw new InvalidOperationException($"The scan engine could not be started. {ex.Message}", ex);
        }

        process.BeginOutputReadLine();
        process.BeginErrorReadLine();

        using (cancellationToken.Register(TryKill))
        {
            await process.WaitForExitAsync(cancellationToken);
            await Task.WhenAll(stdoutDone.Task, stderrDone.Task);
        }

        return process.ExitCode;

        void TryKill()
        {
            try
            {
                if (!process.HasExited)
                {
                    process.Kill(); // Only on Linux does the engine start others, and looking for them takes a while.
                }
            }
            catch
            {
                // The process already exited; nothing to stop.
            }
        }
    }

    private static string TrimLogTail(string log)
    {
        if (string.IsNullOrWhiteSpace(log))
        {
            return "no output";
        }

        string[] lines = log.Split(['\r', '\n'], StringSplitOptions.RemoveEmptyEntries);
        int skip = Math.Max(0, lines.Length - 3);
        string tail = string.Join(" | ", lines.Skip(skip).Select(l => l.Trim()));
        return tail.Length > 300 ? tail.Substring(0, 300) + "…" : tail;
    }
}
