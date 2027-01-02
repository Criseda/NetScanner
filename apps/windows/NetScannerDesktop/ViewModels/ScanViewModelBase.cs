using System;
using System.Diagnostics;
using System.Threading;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.ViewModels;

/// <summary>
/// What the Discovery and Port scan pages share: running one engine scan
/// at a time with cancel, a ticking status line, the progress bar,
/// the notice InfoBar, and the dialog/save hooks the view provides.
/// </summary>
public abstract partial class ScanViewModelBase : ObservableObject
{
    protected readonly INetScannerService Scanner;
    protected readonly ScanCallbacks Callbacks = new();
    private CancellationTokenSource? runningScan;
    private Action? refreshProgress;
    private Stopwatch? scanStopwatch;
    private ProgressTracker tracker = new();

    protected ScanViewModelBase(INetScannerService scanner, string defaultSortColumn)
    {
        Scanner = scanner;
        sortColumn = defaultSortColumn;
    }

    /// <summary>Set by the view: (suggestedName, extension, content) -> saved path or null.</summary>
    public Func<string, string, string, Task<string?>>? SaveFileAsync { get; set; }

    /// <summary>The last scan of this page, for a bug report.</summary>
    public Diagnostics Diagnostics { get; } = new();

    /// <summary>Set by the view: says a message to a screen reader.</summary>
    public Action<string>? Announce { get; set; }

    /// <summary>Set by the view to confirm unusually large scans.</summary>
    public Func<string, Task<bool>>? ConfirmLargeScanAsync { get; set; }

    [ObservableProperty]
    private bool isScanning;

    [ObservableProperty]
    private bool isEngineMissing;

    [ObservableProperty]
    private string statusText = string.Empty;

    [ObservableProperty]
    private bool isNoticeOpen;

    [ObservableProperty]
    private string noticeText = string.Empty;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsErrorNotice))]
    private InfoBarSeverity noticeSeverity = InfoBarSeverity.Informational;

    /// <summary>Something for a bug report, if it keeps happening.</summary>
    public bool IsErrorNotice => NoticeSeverity == InfoBarSeverity.Error;

    private bool isProgressStatus;

    /// <summary>
    /// A screen reader hears every status except one that counts on: that of
    /// a running scan changes several times a second.
    /// </summary>
    partial void OnStatusTextChanged(string value)
    {
        if (!isProgressStatus)
        {
            Announce?.Invoke(value);
        }
    }

    /// <summary>For a status that only counts on, such as a time.</summary>
    protected void SetStatusQuietly(string status)
    {
        isProgressStatus = true;
        StatusText = status;
        isProgressStatus = false;
    }

    /// <summary>
    /// Latest engine progress event of the running scan; null before the
    /// first one, while the bar is indeterminate.
    /// </summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsProgressIndeterminate), nameof(ProgressPercent))]
    private ScanProgress? currentProgress;

    public bool IsProgressIndeterminate => CurrentProgress is null;

    public double ProgressPercent => CurrentProgress?.Percent ?? 0;

    private TimeSpan ScanElapsed => scanStopwatch?.Elapsed ?? TimeSpan.Zero;

    /// <summary>
    /// Progress&lt;ScanProgress&gt; target. Shows the latest event, unless the
    /// tracker finds it stale; a new phase restarts the bar from its own zero.
    /// </summary>
    protected void ReportScanProgress(ScanProgress progress)
    {
        if (!IsScanning || !tracker.Update(progress, ScanElapsed))
        {
            return;
        }

        CurrentProgress = progress;
        RefreshProgress();
    }

    /// <summary>"42% · about 5s left"-style tail for the status line, or empty.</summary>
    protected string ProgressStatusPart(bool withRemaining)
    {
        if (CurrentProgress is not { } progress)
        {
            return string.Empty;
        }

        string text = progress.Text;
        if (withRemaining && tracker.Remaining(ScanElapsed) is { } left)
        {
            text += $" • about {FormatRemaining(left)} left";
        }

        return text;
    }

    private static string FormatRemaining(TimeSpan left) => left.TotalMinutes >= 1
        ? $"{(int)Math.Ceiling(left.TotalMinutes)} min"
        : $"{Math.Max(1, (int)Math.Ceiling(left.TotalSeconds))}s";

    partial void OnIsScanningChanged(bool value)
    {
        scanChangedAt = Environment.TickCount64;
        OnScanStateChanged();
    }

    partial void OnIsEngineMissingChanged(bool value) => OnScanStateChanged();

    /// <summary>
    /// Scanning started/stopped or the engine appeared/vanished: refresh
    /// the Scan command and anything derived from those.
    /// </summary>
    protected abstract void OnScanStateChanged();

    /// <summary>
    /// Runs one scan with the shared plumbing: starts new diagnostics, clears the notice,
    /// ticks <paramref name="progressStatus"/> into the status line (and on
    /// <see cref="RefreshProgress"/>), and turns cancellation and failures
    /// into a status line / error notice.
    /// </summary>
    /// <param name="clearResults">
    /// Called once the scan counts as running. Before that, an empty list
    /// would hide the column headings for a moment, and one that has the focus
    /// would lose it.
    /// </param>
    /// <param name="starting">
    /// What has to be looked up before <paramref name="clearResults"/>. The
    /// scan counts as running by then, so that a press of Scan always shows.
    /// </param>
    /// <param name="ending">Runs last, however the scan ended, while it still counts as running.</param>
    protected async Task<ScanOutcome> RunScanAsync(
        Action clearResults,
        Func<TimeSpan, string> progressStatus,
        Func<CancellationToken, Stopwatch, Task> scan,
        Func<TimeSpan, string> cancelledStatus,
        Func<Task>? starting = null,
        Func<Task>? ending = null)
    {
        HideNotice();
        Diagnostics.ScanStarted();

        using var cts = new CancellationTokenSource();
        runningScan = cts;
        var stopwatch = Stopwatch.StartNew();
        scanStopwatch = stopwatch;
        tracker = new ProgressTracker();
        CurrentProgress = null;
        refreshProgress = () => SetStatusQuietly(progressStatus(stopwatch.Elapsed));

        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(200) };
        timer.Tick += (_, _) => RefreshProgress();
        IsScanning = true;
        Announce?.Invoke("Scan started.");
        timer.Start();

        try
        {
            try
            {
                if (starting is not null)
                {
                    RefreshProgress();
                    await starting().WaitAsync(cts.Token);
                }
            }
            finally
            {
                clearResults();
            }

            RefreshProgress();
            await scan(cts.Token, stopwatch);
            return ScanOutcome.Finished;
        }
        catch (OperationCanceledException)
        {
            // CurrentProgress still holds where it stopped.
            StatusText = cancelledStatus(stopwatch.Elapsed);
            return ScanOutcome.Cancelled;
        }
        catch (Exception ex)
        {
            ShowNotice(ex.Message, InfoBarSeverity.Error);
            StatusText = "Scan failed.";
            return ScanOutcome.Failed;
        }
        finally
        {
            timer.Stop();
            Callbacks.End();
            refreshProgress = null;
            try
            {
                if (ending is not null)
                {
                    await ending();
                }
            }
            finally
            {
                scanStopwatch = null;
                CurrentProgress = null;
                runningScan = null;
                IsScanning = false;
            }
        }
    }

    /// <summary>Re-render the progress status now (e.g. when a result arrives).</summary>
    protected void RefreshProgress() => refreshProgress?.Invoke();

    [RelayCommand]
    private void Cancel() => runningScan?.Cancel();

    private long scanChangedAt = long.MinValue / 2;

    /// <summary>
    /// False for a moment after a scan has started or ended, for the button
    /// that does both. A click then was meant for what the button said before:
    /// the second one of a double-click, or a Stop just as the scan ended.
    /// </summary>
    public bool IsScanButtonReady => Environment.TickCount64 - scanChangedAt > 500;

    protected static string FormatElapsed(TimeSpan elapsed) => elapsed.TotalMinutes >= 1
        ? $"{(int)elapsed.TotalMinutes}m {elapsed.Seconds:D2}s"
        : $"{elapsed.TotalSeconds:F1}s";

    // Results table sorting ------------------------------------------------------

    /// <summary>Column the results table is sorted by: the key its header passes to <see cref="SortByCommand"/>.</summary>
    [ObservableProperty]
    private string sortColumn;

    [ObservableProperty]
    private bool sortDescending;

    /// <summary>Header click: sort by that column, or flip the direction if it already is.</summary>
    [RelayCommand]
    private void SortBy(string column)
    {
        if (column == SortColumn)
        {
            SortDescending = !SortDescending;
        }
        else
        {
            SortColumn = column;
            SortDescending = false;
        }

        ApplySort();
        Announce?.Invoke(SortLabel(SortColumn, SortColumn, SortDescending));
    }

    /// <summary>Re-sort the results for <see cref="SortColumn"/> and <see cref="SortDescending"/>.</summary>
    protected abstract void ApplySort();

    /// <summary>
    /// Arrow shown in a column header. Bound as an x:Bind function of the
    /// sort state, so every header refreshes when the sort changes.
    /// </summary>
    public string SortGlyph(string column, string sortColumn, bool descending) =>
        TableSort.Glyph(column, sortColumn, descending);

    /// <summary>What a column header is called, for a screen reader. Bound as <see cref="SortGlyph"/>.</summary>
    public string SortLabel(string column, string sortColumn, bool descending) =>
        TableSort.Label(ColumnName(column), column == sortColumn, descending);

    /// <summary>A column as it reads after "Sort by".</summary>
    protected abstract string ColumnName(string column);

    /// <summary>Progress&lt;string&gt; target for engine output lines.</summary>
    protected void AppendLogLine(string line) => Diagnostics.Append(line);

    // Helpers ------------------------------------------------------------------

    protected void ShowNotice(string text, InfoBarSeverity severity)
    {
        NoticeText = text;
        NoticeSeverity = severity;
        IsNoticeOpen = true;
        if (severity == InfoBarSeverity.Error)
        {
            Diagnostics.Failed(text);
        }
    }

    protected void HideNotice() => IsNoticeOpen = false;

    public void CopyToClipboard(string text, string status)
    {
        ClipboardText.Copy(text);
        if (StatusText == status)
        {
            Announce?.Invoke(status); // copied again
        }

        StatusText = status;
    }

    /// <summary>Saves via the view's picker, falling back to Documents\NetScanner.</summary>
    protected async Task SaveCsvAsync(string name, string csv, string what)
    {
        string? path;
        try
        {
            path = SaveFileAsync is not null
                ? await SaveFileAsync(name, ".csv", csv)
                : await ResultExporter.SaveTextAsync(name, ".csv", csv);
        }
        catch (Exception ex)
        {
            // The chosen file can be locked, and the fallback folder protected.
            ShowNotice($"Couldn’t save the export: {ex.Message}", InfoBarSeverity.Error);
            return;
        }

        StatusText = path is null ? "Export cancelled." : $"Saved {what} to {path}.";
    }

    /// <summary>Probes the engine once at startup; with an error notice when it is missing.</summary>
    protected async Task ProbeEngineAsync()
    {
        try
        {
            await Scanner.GetVersionAsync(CancellationToken.None);
            IsEngineMissing = false;
        }
        catch (Exception ex)
        {
            IsEngineMissing = true;
            ShowNotice(ex.Message, InfoBarSeverity.Error);
        }
    }
}
