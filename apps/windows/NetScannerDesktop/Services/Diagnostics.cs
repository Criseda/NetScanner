using System;
using System.Collections.Generic;
using System.Text;
using System.Text.RegularExpressions;

namespace NetScannerDesktop.Services;

/// <summary>
/// What a bug report needs: the versions, and what the engine said during the
/// last scan. Kept in memory only.
/// </summary>
public static partial class Diagnostics
{
    private static EngineLog? lastScan;
    private static string? lastError;

    /// <summary>A scan started, of any page. Its lines go to <paramref name="log"/>.</summary>
    public static void ScanStarted(EngineLog log)
    {
        lastScan = log;
        lastError = null;
    }

    /// <summary>A scan, or the start of the engine, failed.</summary>
    public static void Failed(string error) => lastError = error;

    /// <param name="versions">The app, the engine and Windows, one per line.</param>
    /// <param name="isPrivate">Leaves out what tells about the network: see <see cref="Redact"/>.</param>
    public static string Report(string versions, bool isPrivate)
    {
        var report = new StringBuilder(versions).AppendLine();
        if (lastError is not null)
        {
            report.AppendLine().Append("Error: ").AppendLine(lastError);
        }

        string output = lastScan?.ToString() ?? string.Empty;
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
        // Names first, as one can hold an address ("ip-192-168-1-7"), and also
        // where a message repeats one.
        var names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        text = Hostname().Replace(text, m => m.Groups[1].Value + Number(names, "name", m.Groups[2].Value) + "\"");
        text = Ip().Replace(text, Numbered("ip"));
        return Mac().Replace(text, Numbered("mac"));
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

    [GeneratedRegex("(\"hostname\"\\s*:\\s*\")((?:[^\"\\\\]|\\\\.)*)\"")]
    private static partial Regex Hostname();

    [GeneratedRegex(@"(?<![\d.])\d{1,3}(?:\.\d{1,3}){3}(?![\d.]*\d)")]
    private static partial Regex Ip();

    [GeneratedRegex("(?<![0-9a-f:-])[0-9a-f]{2}(?:[:-][0-9a-f]{2}){5}(?![0-9a-f:-])", RegexOptions.IgnoreCase)]
    private static partial Regex Mac();
}
