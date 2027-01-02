using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

namespace NetScannerDesktop.Services;

/// <summary>
/// What a bug report needs: the versions, and what the engine said during a
/// scan. Kept in memory only. Each page has its own, as scans of several pages
/// can run at the same time.
/// </summary>
public sealed partial class Diagnostics
{
    private EngineLog log = new();
    private string? error;

    /// <summary>Of the page where a scan started, or something failed, last.</summary>
    public static Diagnostics Latest { get; private set; } = new();

    public void ScanStarted()
    {
        log = new EngineLog();
        error = null;
        Latest = this;
    }

    public void Append(string line) => log.Append(line);

    public void Failed(string message)
    {
        error = message;
        Latest = this;
    }

    /// <param name="versions">The app, the engine and Windows, one per line.</param>
    /// <param name="isPrivate">Leaves out what tells about the network: see <see cref="Redact"/>.</param>
    public string Report(string versions, bool isPrivate)
    {
        var report = new StringBuilder(versions).AppendLine();
        if (error is not null)
        {
            report.AppendLine().Append("Error: ").AppendLine(error);
        }

        string output = log.ToString();
        report.AppendLine().AppendLine(output.Length > 0 ? "Output of the last scan:" : "No scan since the app was opened.");
        if (output.Length > 0)
        {
            report.AppendLine(output);
        }

        string text = WithoutUserFolder(report.ToString(), Environment.GetFolderPath(Environment.SpecialFolder.UserProfile));
        return isPrivate ? Redact(text) : text;
    }

    /// <summary>
    /// Replaces addresses, MAC addresses and the names of devices. Each gets a
    /// number, so that the report still shows which lines are about the same
    /// device. Manufacturers and ports stay: they help to find a bug, and say
    /// little without the rest.
    /// </summary>
    public static string Redact(string text)
    {
        // A stopped engine can leave half a line, and the message of a failed
        // scan is cut to fit. Half a name or address tells enough, and the
        // other patterns do not know it, so a value without an end goes whole.
        text = CutOffValue().Replace(text, "$1(cut off)");

        // Names first, as one can hold an address ("ip-192-168-1-7"), and also
        // where a message repeats one.
        var names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        text = Hostname().Replace(text, m => m.Groups[1].Value + Number(names, "name", m.Groups[2].Value) + "\"");
        text = Ip().Replace(text, Numbered("ip"));
        text = Mac().Replace(text, Numbered("mac"));

        // What is left of an address before the "…" of a message that was cut,
        // or before the " | " between its lines.
        return CutOffAddress().Replace(text, "(cut off)");
    }

    private static MatchEvaluator Numbered(string what)
    {
        var known = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        return m => Number(known, what, m.Value);
    }

    private static string Number(Dictionary<string, string> known, string what, string value)
    {
        if (!known.TryGetValue(value, out string? number))
        {
            known[value] = number = $"{what}-{known.Count + 1}";
        }

        return number;
    }

    /// <summary>The folder of the app is often below it, and it has the name of the user.</summary>
    public static string WithoutUserFolder(string text, string folder) =>
        folder.Length == 0 ? text : text.Replace(folder, "%USERPROFILE%", StringComparison.OrdinalIgnoreCase);

    [GeneratedRegex("""("\s*:\s*")(?:[^"\\\r\n]|\\[^\r\n])*\\?(?=[\r\n]|\z)""")]
    private static partial Regex CutOffValue();

    [GeneratedRegex(@"(?<![\w.:-])[0-9a-f]+(?:[.:-][0-9a-f]*)+(?=\u2026| \| )", RegexOptions.IgnoreCase)]
    private static partial Regex CutOffAddress();

    [GeneratedRegex("(\"hostname\"\\s*:\\s*\")((?:[^\"\\\\\r\n]|\\\\.)*)\"")]
    private static partial Regex Hostname();

    [GeneratedRegex(@"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.]*\d)")]
    private static partial Regex Ip();

    [GeneratedRegex("(?<![0-9a-f:-])[0-9a-f]{2}(?:[:-][0-9a-f]{2}){5}(?![0-9a-f:-])", RegexOptions.IgnoreCase)]
    private static partial Regex Mac();
}
