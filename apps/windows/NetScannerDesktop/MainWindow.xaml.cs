using System;
using System.IO;
using System.Linq;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;
using NetScannerDesktop.Views;
using Windows.Graphics;

namespace NetScannerDesktop;

/// <summary>
/// App shell: a TitleBar plus a NavigationView that hosts one page per
/// scan type. Scan logic lives in the page view-models, not here. This
/// also owns the responsive behavior (nav pane + page layout) and the
/// minimum window size, both measured in logical pixels so display
/// scaling doesn't shift them.
/// </summary>
public sealed partial class MainWindow : Window
{
    private const int DefaultWindowWidth = 1280;
    private const int DefaultWindowHeight = 800;
    private const int MinWindowWidth = 640;
    private const int MinWindowHeight = 540;

    // Below this window width the nav pane collapses to its icon rail
    // and the pages tighten their margins to leave room for the tables.
    private const double WideLayoutMinWidth = 1100;

    private double lastWidth = DefaultWindowWidth;
    private bool? currentWideMode;
    private bool isClosed;

    public MainWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        SystemBackdrop = new Microsoft.UI.Xaml.Media.MicaBackdrop();

        AppWindow.Title = "NetScanner";
        string icon = Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico");
        if (File.Exists(icon))
        {
            AppWindow.SetIcon(icon);
        }

        nint hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
        RestorePlacement(hwnd);

        // Moving to a monitor with another scale changes the physical
        // size of our logical minimum.
        RootGrid.Loaded += (_, _) =>
            RootGrid.XamlRoot.Changed += (root, _) => ApplyMinimumSize(root.RasterizationScale);

        SizeChanged += (_, args) => UpdateResponsiveLayout(args.Size.Width);
        ContentFrame.Navigated += ContentFrame_Navigated;
        RootGrid.ActualThemeChanged += (_, _) =>
        {
            QueueCaptionButtons();
            UpdateResizeBackground();
        };
        AppTitleBar.Loaded += (_, _) => QueueCaptionButtons();
        Activated += (_, _) => QueueCaptionButtons();
        Closed += (_, _) =>
        {
            isClosed = true;
            SavePlacement(hwnd);
        };
        ApplySavedTheme();

        NavigateTo("Discovery");
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern uint GetDpiForWindow(nint hwnd);

    /// <summary>
    /// Opens the window as it was closed, or at the default size where
    /// Windows puts it. If its monitor is gone, it goes to the nearest one.
    /// </summary>
    private void RestorePlacement(nint hwnd)
    {
        if (WindowPlacement.Parse(AppSettings.GetString(AppSettings.WindowPlacement)) is not { } saved)
        {
            double defaultScale = GetDpiForWindow(hwnd) / 96.0;
            AppWindow.Resize(new SizeInt32(
                (int)(DefaultWindowWidth * defaultScale), (int)(DefaultWindowHeight * defaultScale)));
            ApplyMinimumSize(defaultScale);
            return;
        }

        DisplayArea display = DisplayArea.GetFromRect(
            new RectInt32(saved.X, saved.Y, saved.Width, saved.Height), DisplayAreaFallback.Nearest);
        RectInt32 work = display.WorkArea;
        int dpi = GetDpiForMonitor(Microsoft.UI.Win32Interop.GetMonitorFromDisplayId(display.DisplayId), 0, out uint dpiX, out _) == 0
            ? (int)dpiX : (int)GetDpiForWindow(hwnd);
        ApplyMinimumSize(dpi / 96.0);
        ScreenArea area = saved.FitTo(new ScreenArea(work.X, work.Y, work.Width, work.Height), dpi);

        // Twice: a window that crosses to a monitor with another scaling is
        // resized for it, on top of the size asked for.
        AppWindow.MoveAndResize(new RectInt32(area.X, area.Y, area.Width, area.Height));
        AppWindow.MoveAndResize(new RectInt32(area.X, area.Y, area.Width, area.Height));

        if (saved.IsMaximized && AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.Maximize();
        }
    }

    /// <summary>
    /// A maximised or minimised window also has the place it goes back to,
    /// which is the one to keep.
    /// </summary>
    private static void SavePlacement(nint hwnd)
    {
        var placement = new WINDOWPLACEMENT { Length = System.Runtime.InteropServices.Marshal.SizeOf<WINDOWPLACEMENT>() };
        if (!GetWindowPlacement(hwnd, ref placement))
        {
            return;
        }

        // Windows gives that place from the corner of the work area, which
        // a taskbar at the top or left moves.
        RECT normal = placement.Normal;
        DisplayArea display = DisplayArea.GetFromRect(
            new RectInt32(normal.Left, normal.Top, normal.Right - normal.Left, normal.Bottom - normal.Top),
            DisplayAreaFallback.Nearest);
        var saved = new WindowPlacement(
            normal.Left + display.WorkArea.X - display.OuterBounds.X,
            normal.Top + display.WorkArea.Y - display.OuterBounds.Y,
            normal.Right - normal.Left,
            normal.Bottom - normal.Top,
            (int)GetDpiForWindow(hwnd),
            placement.ShowCommand == ShowMaximized ||
                (placement.ShowCommand == ShowMinimized && (placement.Flags & RestoreToMaximized) != 0));
        AppSettings.SetString(AppSettings.WindowPlacement, saved.ToString());
    }

    private const int ShowMinimized = 2;
    private const int ShowMaximized = 3;
    private const int RestoreToMaximized = 2;

    private struct WINDOWPLACEMENT
    {
        public int Length, Flags, ShowCommand, MinX, MinY, MaxX, MaxY;
        public RECT Normal;
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool GetWindowPlacement(nint hwnd, ref WINDOWPLACEMENT placement);

    [System.Runtime.InteropServices.DllImport("shcore.dll")]
    private static extern int GetDpiForMonitor(nint monitor, int type, out uint dpiX, out uint dpiY);

    /// <summary>Presenter minimums are physical pixels; ours are logical.</summary>
    private void ApplyMinimumSize(double scale)
    {
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)(MinWindowWidth * scale);
            presenter.PreferredMinimumHeight = (int)(MinWindowHeight * scale);
        }
    }

    /// <summary>0 = follow Windows, 1 = light, 2 = dark (Settings page).</summary>
    public void ApplySavedTheme() =>
        ApplyTheme(Services.AppSettings.GetInt(Services.AppSettings.AppTheme, 0) switch
        {
            1 => ElementTheme.Light,
            2 => ElementTheme.Dark,
            _ => ElementTheme.Default,
        });

    /// <summary>
    /// Themes the content and the caption buttons together. With Default
    /// both follow the Windows app mode live, like the Settings app.
    /// </summary>
    public void ApplyTheme(ElementTheme theme)
    {
        RootGrid.RequestedTheme = theme;
        AppWindow.TitleBar.PreferredTheme = theme switch
        {
            ElementTheme.Light => TitleBarTheme.Light,
            ElementTheme.Dark => TitleBarTheme.Dark,
            _ => TitleBarTheme.UseDefaultAppMode,
        };
        QueueCaptionButtons();
        UpdateResizeBackground();
    }

    /// <summary>
    /// The TitleBar control colours the caption buttons itself, on the same
    /// events as we do, and keeps the theme from before a change: white
    /// glyphs on a light title bar. Queued, ours come after its own.
    /// </summary>
    private void QueueCaptionButtons() =>
        DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, UpdateCaptionButtons);

    /// <summary>
    /// Colours the minimize, maximize and close glyphs for the theme in
    /// use, which can differ from the Windows theme that they follow.
    /// </summary>
    private void UpdateCaptionButtons()
    {
        // Closing deactivates the window, which queues this once more. By
        // now it is gone, and touching its title bar would crash the app.
        if (isClosed)
        {
            return;
        }

        AppWindowTitleBar bar = AppWindow.TitleBar;
        if (new Windows.UI.ViewManagement.AccessibilitySettings().HighContrast)
        {
            // High contrast has its own colours, chosen by the user.
            bar.ButtonForegroundColor = null;
            bar.ButtonHoverForegroundColor = null;
            bar.ButtonPressedForegroundColor = null;
            bar.ButtonInactiveForegroundColor = null;
            return;
        }

        bool light = RootGrid.ActualTheme == ElementTheme.Light;
        Windows.UI.Color glyph = light ? Microsoft.UI.Colors.Black : Microsoft.UI.Colors.White;
        bar.ButtonForegroundColor = glyph;
        bar.ButtonHoverForegroundColor = glyph;
        bar.ButtonPressedForegroundColor = glyph;
        bar.ButtonInactiveForegroundColor = light
            ? Windows.UI.Color.FromArgb(255, 0x8A, 0x8A, 0x8A)
            : Windows.UI.Color.FromArgb(255, 0x78, 0x78, 0x78);
    }

    private nint resizeBrush;
    private SubclassProc? eraseProc;

    /// <summary>
    /// When the window grows faster than XAML re-renders, the newly exposed
    /// strip used to flash black: WinUI answers WM_ERASEBKGND without
    /// painting (and a class background brush is never used). Paint that
    /// strip ourselves with the Mica base colour of the current theme, so a
    /// fast resize shows plain app background until the content catches
    /// up. Measured: black resize frames went from 24/27 to 0/27.
    /// </summary>
    private void UpdateResizeBackground()
    {
        // Mica base: #202020 dark, #F3F3F3 light. COLORREF is 0x00BBGGRR.
        uint color = RootGrid.ActualTheme == ElementTheme.Light ? 0x00F3F3F3u : 0x00202020u;
        nint old = resizeBrush;
        resizeBrush = CreateSolidBrush(color);
        if (old != 0)
        {
            DeleteObject(old);
        }

        if (eraseProc is null)
        {
            nint hwnd = WinRT.Interop.WindowNative.GetWindowHandle(this);
            eraseProc = EraseSubclass; // field keeps the delegate alive for native code
            SetWindowSubclass(hwnd, eraseProc, 1, 0);
            Closed += (_, _) =>
            {
                RemoveWindowSubclass(hwnd, eraseProc, 1);
                DeleteObject(resizeBrush);
                resizeBrush = 0;
            };
        }
    }

    private nint EraseSubclass(nint hWnd, uint msg, nuint wParam, nint lParam, nuint id, nuint data)
    {
        const uint WM_ERASEBKGND = 0x0014;
        if (msg == WM_ERASEBKGND && resizeBrush != 0 && GetClientRect(hWnd, out RECT rect))
        {
            FillRect((nint)wParam, ref rect, resizeBrush);
            return 1;
        }

        return DefSubclassProc(hWnd, msg, wParam, lParam);
    }

    private delegate nint SubclassProc(nint hWnd, uint msg, nuint wParam, nint lParam, nuint id, nuint data);

    private struct RECT
    {
        public int Left, Top, Right, Bottom;
    }

    [System.Runtime.InteropServices.DllImport("comctl32.dll")]
    private static extern bool SetWindowSubclass(nint hWnd, SubclassProc proc, nuint id, nuint data);

    [System.Runtime.InteropServices.DllImport("comctl32.dll")]
    private static extern bool RemoveWindowSubclass(nint hWnd, SubclassProc proc, nuint id);

    [System.Runtime.InteropServices.DllImport("comctl32.dll")]
    private static extern nint DefSubclassProc(nint hWnd, uint msg, nuint wParam, nint lParam);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool GetClientRect(nint hWnd, out RECT rect);

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern int FillRect(nint hdc, ref RECT rect, nint brush);

    [System.Runtime.InteropServices.DllImport("gdi32.dll")]
    private static extern nint CreateSolidBrush(uint color);

    [System.Runtime.InteropServices.DllImport("gdi32.dll")]
    private static extern bool DeleteObject(nint handle);

    private void AppTitleBar_PaneToggleRequested(TitleBar sender, object args) =>
        Nav.IsPaneOpen = !Nav.IsPaneOpen;

    private void ContentFrame_Navigated(object sender, Microsoft.UI.Xaml.Navigation.NavigationEventArgs e)
    {
        UpdateNavSelectionForPage(e.SourcePageType);
        UpdateResponsiveLayout(lastWidth, force: true);
    }

    private void UpdateNavSelectionForPage(Type? pageType)
    {
        if (pageType == typeof(SettingsPage))
        {
            Nav.SelectedItem = Nav.SettingsItem;
            return;
        }

        string? targetTag = pageType == typeof(PortScanPage) ? "Ports"
            : pageType == typeof(DiscoveryPage) ? "Discovery"
            : null;

        Nav.SelectedItem = Nav.MenuItems
            .OfType<NavigationViewItem>()
            .FirstOrDefault(item => (item.Tag as string) == targetTag) ?? Nav.SelectedItem;
    }

    private void Nav_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (args.IsSettingsSelected)
        {
            NavigateTo("Settings");
        }
        else if (args.SelectedItem is NavigationViewItem { Tag: string tag })
        {
            NavigateTo(tag);
        }
    }

    /// <summary>
    /// One place drives both the nav pane and the page layout from the
    /// window width (logical pixels). A wide window gets an open pane and
    /// roomy margins, a narrow one the icon rail and tight margins.
    /// </summary>
    private void UpdateResponsiveLayout(double windowWidth, bool force = false)
    {
        lastWidth = windowWidth;
        bool wide = windowWidth >= WideLayoutMinWidth;

        if (!force && currentWideMode == wide)
        {
            return;
        }

        currentWideMode = wide;
        Nav.PaneDisplayMode = wide
            ? NavigationViewPaneDisplayMode.Auto
            : NavigationViewPaneDisplayMode.LeftCompact;

        if (ContentFrame.Content is IResponsivePage page)
        {
            page.SetWideLayout(wide);
        }
    }

    private void NavigateTo(string tag)
    {
        Type target = tag switch
        {
            "Ports" => typeof(PortScanPage),
            "Settings" => typeof(SettingsPage),
            _ => typeof(DiscoveryPage),
        };

        if (ContentFrame.Content?.GetType() != target)
        {
            ContentFrame.Navigate(target);
        }
    }

    /// <summary>Discovery handoff: open Port scan for a device.</summary>
    public void NavigateToPortScan(PortScanRequest request) =>
        ContentFrame.Navigate(typeof(PortScanPage), request);

    /// <summary>Show result counts as native InfoBadges on the nav items.</summary>
    public void SetDiscoveryBadge(int count) => SetNavBadge("Discovery", count);

    public void SetPortBadge(int count) => SetNavBadge("Ports", count);

    private void SetNavBadge(string tag, int count)
    {
        if (Nav.MenuItems.OfType<NavigationViewItem>().FirstOrDefault(i => (i.Tag as string) == tag) is { } item)
        {
            item.InfoBadge = count > 0 ? new InfoBadge { Value = count } : null;
        }
    }
}

/// <summary>Pages that adapt their layout to the window width class.</summary>
public interface IResponsivePage
{
    void SetWideLayout(bool wide);
}
