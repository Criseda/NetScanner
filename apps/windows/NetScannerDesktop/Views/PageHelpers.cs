using System;
using System.Collections.Generic;
using System.Threading.Tasks;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;
using Windows.UI.Core;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.Views;

/// <summary>
/// View plumbing shared by the Discovery and Port scan pages, which are
/// laid out the same way: the title and the commands, the fields of the
/// scan, the results and a status bar.
/// </summary>
internal static class PageHelpers
{
    public static MainWindow? Shell => (Application.Current as App)?.MainAppWindow;

    public static async Task<bool> ConfirmLargeScanAsync(XamlRoot root, string message, string title = "Large scan")
    {
        var dialog = new ContentDialog
        {
            Title = title,
            Content = message,
            PrimaryButtonText = "Scan anyway",
            CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Close,
            XamlRoot = root,
        };
        return await dialog.ShowAsync() == ContentDialogResult.Primary;
    }

    public static Task<string?> SaveFileAsync(string name, string extension, string content) =>
        FileSaver.SaveTextWithPickerAsync(Shell, name, extension, content);

    /// <summary>
    /// Opens the list of a box with everything in it on focus, like a combo
    /// box, and narrows it down while typing.
    /// </summary>
    /// <param name="filter">Fills the list with what matches; everything for an empty text.</param>
    public static void FilterWhileTyping(AutoSuggestBox box, Action<string> filter)
    {
        string textOnFocus = string.Empty;
        box.GotFocus += (_, _) =>
        {
            textOnFocus = box.Text;
            filter(string.Empty);
            box.IsSuggestionListOpen = box.Items.Count > 0;
        };
        box.TextChanged += (_, e) =>
        {
            if (e.Reason == AutoSuggestionBoxTextChangeReason.UserInput)
            {
                // Sometimes also reported when the arrow keys leave the list
                // and the text from before comes back. Nobody typed that.
                filter(box.Text == textOnFocus ? string.Empty : box.Text);
            }
        };
    }

    /// <summary>
    /// Keeps the text of a box when a key closes its list. The box then puts
    /// back what was last typed, and a text the app filled in was never typed,
    /// so Tab, Esc and the arrow keys emptied it or brought back an old one.
    /// Here Tab keeps what the box shows, which can be a suggestion, and Esc
    /// and going past the end of the list undo the suggestion.
    /// </summary>
    /// <param name="accepted">Called with a suggestion that Tab keeps.</param>
    public static void KeepText(AutoSuggestBox box, Action<string>? accepted = null)
    {
        string? before = null; // the text that a highlighted suggestion replaced
        bool isHighlighted = false;

        box.SuggestionChosen += (_, _) => isHighlighted = true;
        box.PreviewKeyDown += (_, e) =>
        {
            if (!box.IsSuggestionListOpen)
            {
                before = null;
                return;
            }

            switch (e.Key)
            {
                case VirtualKey.Up or VirtualKey.Down:
                    before ??= box.Text;
                    isHighlighted = false;
                    break;

                case VirtualKey.Tab:
                    string kept = box.Text;
                    box.IsSuggestionListOpen = false;
                    box.Text = kept;
                    if (before is not null && isHighlighted)
                    {
                        accepted?.Invoke(kept);
                    }

                    before = null;
                    break;

                case VirtualKey.Escape:
                    string undone = before ?? box.Text;
                    before = null;
                    box.IsSuggestionListOpen = false;
                    box.Text = undone;
                    e.Handled = true; // Only closes the list; the next one cancels a scan.
                    break;

                default:
                    before = null; // Typing makes a suggestion the user's own text.
                    break;
            }
        };
        box.PreviewKeyUp += (_, e) =>
        {
            // On release, as the box itself only acts on a key after PreviewKeyDown.
            if (e.Key is VirtualKey.Up or VirtualKey.Down && !isHighlighted && before is not null &&
                e.OriginalSource is TextBox { Text: var shown } && shown != before)
            {
                box.Text = shown; // It can lag behind, and setting the same text again does nothing.
                box.Text = before;
            }
        };
    }

    public static async void OpenInBrowser(string address) =>
        await Windows.System.Launcher.LaunchUriAsync(new Uri(address));

    /// <summary>
    /// The row that was double-clicked. Null on the empty space below the rows
    /// and on a button in a row, which has its own action.
    /// </summary>
    public static T? DoubleTappedRow<T>(DoubleTappedRoutedEventArgs e) where T : class
    {
        for (var at = e.OriginalSource as DependencyObject; at is not null; at = VisualTreeHelper.GetParent(at))
        {
            if (at is ButtonBase)
            {
                return null;
            }

            if (at is ListViewItem row)
            {
                return row.Content as T;
            }
        }

        return null;
    }

    private static ListViewItem? RowAt(object source)
    {
        var at = source as DependencyObject;
        while (at is not null and not ListViewItem)
        {
            at = VisualTreeHelper.GetParent(at);
        }

        return at as ListViewItem;
    }

    /// <summary>
    /// Plain Ctrl+C (no Shift or Alt) in a results table: copies the
    /// selected rows. Ctrl+Shift+C stays the page-wide "copy the list".
    /// </summary>
    public static bool IsCopyShortcut(KeyRoutedEventArgs e) =>
        e.Key == VirtualKey.C && IsDown(VirtualKey.Control) && !IsDown(VirtualKey.Shift) && !IsDown(VirtualKey.Menu);

    /// <summary>
    /// The rows a key is meant for. Tab moves the focus into a list without
    /// selecting the row, so without a selection it is that one.
    /// </summary>
    public static IReadOnlyList<T> RowsFor<T>(KeyRoutedEventArgs e, RowSelection<T> selection) where T : class =>
        selection.Rows is { Count: > 0 } rows ? rows
            : (e.OriginalSource as ListViewItem)?.Content is T row ? [row] : [];

    public static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    /// <summary>
    /// Opens the menu of a list for the row that was clicked, or that has the
    /// keyboard focus for Shift+F10 and the menu key. One menu for all rows,
    /// as it can be for several of them.
    /// </summary>
    /// <param name="prepare">Called with the row before the menu opens.</param>
    public static void OpenRowMenu<T>(ListView list, ContextRequestedEventArgs e, Action<T> prepare) where T : class
    {
        if (RowAt(e.OriginalSource) is { Content: T row } container)
        {
            prepare(row);
            var options = new FlyoutShowOptions();
            if (e.TryGetPosition(container, out Windows.Foundation.Point at))
            {
                options.Position = at;
            }

            FlyoutBase.GetAttachedFlyout(list).ShowAt(container, options);
            e.Handled = true;
        }
    }

    /// <summary>In the status bar, where File Explorer has it as well. One row speaks for itself.</summary>
    public static void ShowSelectedCount(TextBlock text, int count)
    {
        text.Text = $"{count:N0} selected";
        ShowIf(count > 1, text);
    }

    public static void ShowIf(bool isShown, params FrameworkElement[] items)
    {
        foreach (FrameworkElement item in items)
        {
            item.Visibility = isShown ? Visibility.Visible : Visibility.Collapsed;
        }
    }

    // The button that starts a scan, and stops it while it runs.
    public static string ScanButtonText(bool isScanning) => isScanning ? "Stop" : "Scan";

    public static string ScanButtonGlyph(bool isScanning) => isScanning ? "\uE71A" : "\uE768";

    public static string ScanButtonTip(bool isScanning) => isScanning ? "Stop (Esc)" : "Scan (F5)";

    public static string ScanButtonName(bool isScanning, string kind) => $"{(isScanning ? "Stop" : "Start")} {kind} scan";

    /// <summary>
    /// The search box is at the right of the scan fields, or below them where
    /// it would not fit.
    /// </summary>
    public static void PlaceSearchBox(Grid form, FrameworkElement box, double besideMinWidth)
    {
        double width = box.Width;
        form.SizeChanged += (_, e) =>
        {
            bool beside = e.NewSize.Width >= besideMinWidth;
            Grid.SetRow(box, beside ? 0 : 1);
            Grid.SetColumn(box, beside ? 1 : 0);
            Grid.SetColumnSpan(box, beside ? 1 : 2);
            box.Width = beside ? width : double.NaN;
            box.Margin = new Thickness(0, beside ? 0 : 8, 0, 0);
        };
    }

    /// <summary>Roomier margins on a wide window, tighter ones beside the icon rail.</summary>
    public static void ApplyPagePadding(bool wide, Grid rootGrid) =>
        rootGrid.Padding = wide ? new Thickness(24, 8, 24, 10) : new Thickness(16, 4, 16, 8);

    /// <summary>In the smallest window, the icon of an empty list gives its room to the text.</summary>
    public static void HideWhenShort(FrameworkElement list, UIElement icon) =>
        list.SizeChanged += (_, e) => icon.Visibility = e.NewSize.Height < 150 ? Visibility.Collapsed : Visibility.Visible;

    /// <summary>The gap above a notice. One that is closed takes no room, and must not leave a gap either.</summary>
    public static Thickness NoticeMargin(bool isOpen) => new(0, isOpen ? 12 : 0, 0, 0);

    /// <summary>Keeps the message of an empty list below the headings, when those show.</summary>
    public static Thickness EmptyStateMargin(bool showHeadings) => new(8, showHeadings ? 36 : 0, 8, 0);

    /// <summary>
    /// Connects the columns of a results table to its headings, its width and
    /// the settings. The table is as wide as its horizontal scroller, or wider
    /// if the columns need that, and then it scrolls sideways. (A scroller
    /// measures its content with unlimited width, so without this the table
    /// would size to its longest text rather than to the window.)
    /// </summary>
    public static void SetUpColumns(
        TableColumns columns, string settingsKey, ScrollViewer scroller, FrameworkElement table, TableHeader header, ListView list)
    {
        columns.Load(AppSettings.GetString(settingsKey));
        header.List = list;
        header.Edited += () => AppSettings.SetString(settingsKey, columns.Save());
        columns.Changed += () => table.Width = columns.TableWidth;
        scroller.SizeChanged += (_, e) => columns.SetViewport(e.NewSize.Width);
    }
}
