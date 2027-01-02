using System;
using System.Runtime.InteropServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Services;
using NetScannerDesktop.ViewModels;

namespace NetScannerDesktop.Views;

/// <summary>Copies what a bug report needs, after saying what is in it.</summary>
public sealed partial class DiagnosticsPanel : UserControl
{
    private readonly SettingsViewModel about = new();

    /// <summary>What to copy: that of a page, or the latest of any.</summary>
    public Diagnostics? Source { get; set; }

    public DiagnosticsPanel()
    {
        InitializeComponent();
        Loaded += (_, _) => CopiedText.Visibility = Visibility.Collapsed; // Opened again.
    }

    private void CopyPrivate_Click(object sender, RoutedEventArgs e) => Copy(isPrivate: true);

    private void CopyAll_Click(object sender, RoutedEventArgs e) => Copy(isPrivate: false);

    private async void Copy(bool isPrivate)
    {
        await about.LoadAsync(); // The version of the engine.
        string versions = string.Join(Environment.NewLine,
            $"NetScanner for Windows {about.AppVersion} ({(about.ShowUpdates ? "installer or zip" : "Microsoft Store")})",
            $"Engine: ns {about.EngineVersion}",
            $"{RuntimeInformation.OSDescription}, {RuntimeInformation.OSArchitecture}");
        ClipboardText.Copy((Source ?? Diagnostics.Latest).Report(versions, isPrivate));
        CopiedText.Visibility = Visibility.Visible;
        CopiedText.Text = isPrivate
            ? "Copied without names and addresses."
            : "Copied, with the names and addresses of your devices.";
    }
}
