using System;

namespace NetScannerDesktop.Models;

/// <summary>
/// The latest progress of one scan, and the times that the time left is
/// worked out from. All times are since the scan started.
/// </summary>
public sealed class ProgressTracker
{
    /// <summary>
    /// The first phase begins with the scan, not with its first report: the
    /// engine reports nothing until the first probes are settled, and that
    /// takes a whole timeout when nobody answers.
    /// </summary>
    private TimeSpan phaseStartedAt = TimeSpan.Zero;

    private TimeSpan reportedAt = TimeSpan.Zero;

    public ScanProgress? Progress { get; private set; }

    /// <summary>
    /// Keeps the report and returns true, unless it is stale. The engine may
    /// skip counts, and a new phase restarts from its own zero, so only a
    /// lower count in the same phase is stale.
    /// </summary>
    public bool Update(ScanProgress progress, TimeSpan elapsed)
    {
        if (Progress is { } current)
        {
            if (current.Phase != progress.Phase)
            {
                phaseStartedAt = elapsed;
            }
            else if (progress.Done < current.Done)
            {
                return false;
            }
        }

        Progress = progress;
        reportedAt = elapsed;
        return true;
    }

    /// <summary>
    /// Time left in the phase, or null when it is too early to tell. It is
    /// worked out when progress is reported and counts down from there.
    /// Probes that get no answer end a whole round at a time, so with a long
    /// timeout there are seconds between two reports, and working it out again
    /// in between would make it go up.
    /// </summary>
    public TimeSpan? Remaining(TimeSpan elapsed)
    {
        if (Progress?.Remaining(reportedAt - phaseStartedAt) is not { } left)
        {
            return null;
        }

        left -= elapsed - reportedAt;
        return left > TimeSpan.Zero ? left : TimeSpan.Zero;
    }
}
