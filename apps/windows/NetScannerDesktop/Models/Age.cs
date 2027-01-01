using System;

namespace NetScannerDesktop.Models;

public static class Age
{
    /// <summary>"5 minutes ago". A time ahead, after the clock was set back, counts as now.</summary>
    public static string Text(TimeSpan age) => age.TotalMinutes < 1 ? "just now"
        : age.TotalHours < 1 ? Ago((int)age.TotalMinutes, "minute")
        : age.TotalDays < 1 ? Ago((int)age.TotalHours, "hour")
        : Ago((int)age.TotalDays, "day");

    private static string Ago(int count, string unit) => $"{count} {unit}{(count == 1 ? "" : "s")} ago";
}
