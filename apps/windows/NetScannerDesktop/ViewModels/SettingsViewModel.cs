using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Microsoft.UI.Xaml;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.ViewModels;

/// <summary>
/// App settings: theme, port scan defaults, history, and the About
/// details. Every change saves immediately, like Windows Settings.
/// </summary>
public sealed partial class SettingsViewModel : ObservableObject
{
    /// <summary>Applies a theme to the running window. Set by the view.</summary>
    public Action<ElementTheme>? ApplyTheme { get; set; }

    // Backing fields are initialised directly so loading saved values does
    // not run the change handlers (which would re-save and re-apply).
    [ObservableProperty]
    private int selectedThemeIndex = AppSettings.GetInt(AppSettings.AppTheme, 0);

    [ObservableProperty]
    private string defaultPortRange = AppSettings.GetString(AppSettings.DefaultPortRange, PortScanViewModel.DefaultPortRange);

    /// <summary>The presets of the Port scan page, and then a range of the user's own.</summary>
    public IReadOnlyList<string> PortChoices { get; } =
        [.. PortScanViewModel.Presets.Select(preset => preset.Display), "Custom range"];

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(IsCustomPortRange))]
    private int selectedPortsIndex = ChoiceOf(AppSettings.GetString(AppSettings.DefaultPortRange, PortScanViewModel.DefaultPortRange));

    public bool IsCustomPortRange => SelectedPortsIndex == PortScanViewModel.Presets.Count;

    private static int ChoiceOf(string range)
    {
        int preset = PortScanViewModel.Presets.ToList().FindIndex(p => p.Range == range);
        return preset < 0 ? PortScanViewModel.Presets.Count : preset;
    }

    /// <summary>A custom range starts as the one before it, and is saved once it is another.</summary>
    partial void OnSelectedPortsIndexChanged(int value)
    {
        if (value >= 0 && value < PortScanViewModel.Presets.Count)
        {
            DefaultPortRange = PortScanViewModel.Presets[value].Range;
        }
    }

    [ObservableProperty]
    private double defaultTimeoutMs = ReadTimeout();

    [ObservableProperty]
    private bool rescanAtLaunch = AppSettings.GetBool(AppSettings.DiscoveryRescanAtLaunch, true);

    partial void OnRescanAtLaunchChanged(bool value) => AppSettings.SetBool(AppSettings.DiscoveryRescanAtLaunch, value);

    [ObservableProperty]
    private string portRangeError = string.Empty;

    [ObservableProperty]
    private string historyStatus = string.Empty;

    [ObservableProperty]
    private string appVersion = GetAppVersion();

    [ObservableProperty]
    private string engineVersion = "…";

    public bool HasPortRangeError => !string.IsNullOrEmpty(PortRangeError);

    public string CrashLogPath => App.CrashLogPath;

    private static double ReadTimeout() =>
        double.TryParse(AppSettings.GetString(AppSettings.DefaultTimeout),
            NumberStyles.Integer, CultureInfo.InvariantCulture, out double t) ? t : double.NaN;

    partial void OnSelectedThemeIndexChanged(int value)
    {
        AppSettings.SetInt(AppSettings.AppTheme, value);
        ApplyTheme?.Invoke(value switch
        {
            1 => ElementTheme.Light,
            2 => ElementTheme.Dark,
            _ => ElementTheme.Default,
        });
    }

    partial void OnDefaultPortRangeChanged(string value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            DefaultPortRange = PortScanViewModel.DefaultPortRange; // as the empty box says
            return;
        }

        if (NetworkValidation.TryParsePortRange(value, out int start, out int end, out string error))
        {
            PortRangeError = string.Empty;
            AppSettings.SetString(AppSettings.DefaultPortRange, NetworkValidation.FormatPortRange(start, end));
        }
        else
        {
            PortRangeError = error;
        }

        OnPropertyChanged(nameof(HasPortRangeError));
    }

    partial void OnDefaultTimeoutMsChanged(double value) =>
        AppSettings.SetString(AppSettings.DefaultTimeout,
            double.IsNaN(value) ? string.Empty : ((int)Math.Clamp(value, 1, 60000)).ToString(CultureInfo.InvariantCulture));

    [RelayCommand]
    private void ClearHistory()
    {
        AppSettings.SetString(AppSettings.DiscoveryRecent, string.Empty);
        AppSettings.SetString(AppSettings.PortRecent, string.Empty);
        bool isGone = SavedScans.Shared.Clear();
        ScanHistoryService.Shared.Clear();
        HistoryStatus = isGone ? "Cleared." : "Saved devices are in use by another program. Try again.";
    }

    public async Task LoadAsync()
    {
        HistoryStatus = string.Empty;

        try
        {
            EngineVersion = await new NetScannerService().GetVersionAsync(CancellationToken.None);
        }
        catch
        {
            EngineVersion = "not found";
        }
    }

    /// <summary>
    /// Where a newer version would be. The app asks nobody by itself: it
    /// contacts nothing but the network that is scanned. The repository also
    /// has the releases of the engine and the macOS app, hence the search.
    /// </summary>
    public Uri ReleasesPage { get; } =
        new("https://github.com/Criseda/NetScanner/releases?q=%22NetScanner+for+Windows%22&expanded=true");

    /// <summary>Only for the installer and the zip: the Microsoft Store updates its own version.</summary>
    public bool ShowUpdates { get; } = GetPackageVersion() is null;

    private static string GetAppVersion() =>
        GetPackageVersion() ?? System.Reflection.Assembly.GetExecutingAssembly().GetName().Version?.ToString(3) ?? "dev";

    /// <summary>Null without a package, which only the Store version has.</summary>
    private static string? GetPackageVersion()
    {
        try
        {
            var v = Windows.ApplicationModel.Package.Current.Id.Version;
            return $"{v.Major}.{v.Minor}.{v.Build}";
        }
        catch
        {
            return null;
        }
    }
}
