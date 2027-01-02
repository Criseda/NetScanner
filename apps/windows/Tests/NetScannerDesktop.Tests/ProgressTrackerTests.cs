using System;
using NetScannerDesktop.Models;
using Xunit;

namespace NetScannerDesktop.Tests;

public class ProgressTrackerTests
{
    private readonly ProgressTracker tracker = new();

    private static ScanProgress Ports(long done) => new(ScanProgress.PortsPhase, done, 1000);

    private static TimeSpan Seconds(double seconds) => TimeSpan.FromSeconds(seconds);

    /// <summary>
    /// The engine reports nothing until the first probes are settled, which
    /// takes a whole timeout when nobody answers.
    /// </summary>
    [Fact]
    public void The_first_phase_begins_with_the_scan()
    {
        Assert.True(tracker.Update(Ports(10), Seconds(10)));
        Assert.True(tracker.Update(Ports(250), Seconds(11)));
        Assert.Equal(Seconds(33), tracker.Remaining(Seconds(11)));
    }

    [Fact]
    public void Later_phases_begin_with_their_first_report()
    {
        tracker.Update(new ScanProgress(ScanProgress.SweepPhase, 254, 254), Seconds(20));
        tracker.Update(Ports(10), Seconds(30));
        tracker.Update(Ports(250), Seconds(33));
        Assert.Equal(Seconds(9), tracker.Remaining(Seconds(33)));
    }

    /// <summary>
    /// A round of probes settles at once, and then nothing is reported until
    /// the next one: the time left must not go up meanwhile.
    /// </summary>
    [Fact]
    public void It_counts_down_between_reports()
    {
        tracker.Update(Ports(500), Seconds(10));
        Assert.Equal(Seconds(10), tracker.Remaining(Seconds(10)));
        Assert.Equal(Seconds(6), tracker.Remaining(Seconds(14)));
        Assert.Equal(TimeSpan.Zero, tracker.Remaining(Seconds(30)));
    }

    [Fact]
    public void A_lower_count_in_the_same_phase_is_ignored()
    {
        tracker.Update(Ports(500), Seconds(10));
        Assert.False(tracker.Update(Ports(400), Seconds(12)));
        Assert.Equal(Ports(500), tracker.Progress);
        Assert.Equal(Seconds(10), tracker.Remaining(Seconds(10)));
    }

    [Fact]
    public void It_says_nothing_before_it_can_tell()
    {
        Assert.Null(tracker.Remaining(Seconds(5)));
        tracker.Update(Ports(10), Seconds(5));
        Assert.Null(tracker.Remaining(Seconds(5)));
    }
}
