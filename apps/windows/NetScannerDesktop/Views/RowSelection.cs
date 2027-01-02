using System;
using System.Collections.Generic;
using System.Collections.Specialized;
using System.Linq;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Data;
using Microsoft.UI.Xaml.Media;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.Views;

/// <summary>
/// The selected rows of a results table. Keeps them, and the scroll position,
/// while the list is sorted, filtered, filled again or a scan moves its rows.
/// </summary>
internal sealed class RowSelection<T> where T : class
{
    private readonly ListView list;
    private readonly Func<IEnumerable<T>> listed;
    private readonly RememberedRows<T> remembered = new();
    private object? rememberedScope;
    private bool isRestoring;
    private bool isSelecting;

    /// <param name="listed">Every row in the list, in order.</param>
    public RowSelection(ListView list, Func<IEnumerable<T>> listed, IEnumerable<INotifyCollectionChanged> sources)
    {
        this.list = list;
        this.listed = listed;
        list.SelectionChanged += OnSelectionChanged;
        foreach (INotifyCollectionChanged source in sources)
        {
            source.CollectionChanged += OnRowsChanged;
        }
    }

    public required Func<T, string> Key { get; init; }

    public required Func<T, IEnumerable<T>, T?> Find { get; init; }

    /// <summary>What the rows belong to. With another one, nothing stays selected.</summary>
    public Func<object?> Scope { get; init; } = () => null;

    /// <summary>A new scan that empties the list starts at the top, and is not to jump once it has more rows.</summary>
    public required Func<bool> IsScanning { get; init; }

    /// <summary>The listed rows that are selected, in the order of the list.</summary>
    public IReadOnlyList<T> Rows
    {
        get
        {
            HashSet<T> selected = list.SelectedItems.OfType<T>().ToHashSet();
            return selected.Count == 0 ? [] : listed().Where(selected.Contains).ToList();
        }
    }

    /// <summary>Other rows are selected, or the same ones are back.</summary>
    public event Action<IReadOnlyList<T>>? Changed;

    public void SelectOnly(T row)
    {
        remembered.Set([row]);
        rememberedScope = Scope();
        Select([row]);
    }

    /// <summary>What a command for a row is for: the whole selection if the row is in it, as in File Explorer.</summary>
    public IReadOnlyList<T> RowsForMenu(T row)
    {
        IReadOnlyList<T> rows = Rows;
        if (!rows.Contains(row))
        {
            SelectOnly(row);
            rows = [row];
        }

        return rows;
    }

    private void OnSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (isSelecting)
        {
            return;
        }

        if (remembered.Change(
            list.SelectedItems.OfType<T>().ToList(), e.AddedItems.OfType<T>(), e.RemovedItems.OfType<T>(), listed(),
            PageHelpers.IsDown(Windows.System.VirtualKey.Control)))
        {
            rememberedScope = Scope();
            Changed?.Invoke(Rows);
        }
        else
        {
            QueueRestore();
        }
    }

    private void OnRowsChanged(object? sender, NotifyCollectionChangedEventArgs e)
    {
        if (e.Action == NotifyCollectionChangedAction.Reset)
        {
            remembered.LoseAll();
            NoteScrollPosition();
            QueueRestore(DispatcherQueuePriority.Normal); // Before the list shows from its top.
        }
        else if (e.OldItems is { } removed)
        {
            remembered.Lose(removed.OfType<T>());
        }

        RestoreMissing();
    }

    /// <summary>Selects what is remembered and not selected, if it is there by now.</summary>
    public void RestoreMissing()
    {
        if (remembered.Rows.Count > list.SelectedItems.Count)
        {
            QueueRestore();
        }
    }

    /// <summary>Once the list has settled.</summary>
    private void QueueRestore(DispatcherQueuePriority priority = DispatcherQueuePriority.Low)
    {
        if (!isRestoring)
        {
            isRestoring = list.DispatcherQueue.TryEnqueue(priority, Restore);
        }
    }

    private void Restore()
    {
        isRestoring = false;
        if (!Equals(rememberedScope, Scope()))
        {
            remembered.Set([]);
            rememberedScope = Scope();
            wantedOffset = 0;
        }

        List<T> rows = listed().ToList();
        if (rows.Count == 0 && IsScanning())
        {
            wantedOffset = 0;
        }

        RestoreScrollPosition();
        Select(remembered.Restore(rows, Key, Find));
    }

    private void Select(IReadOnlyList<T> rows)
    {
        IReadOnlyList<T> before = Rows;
        if (!before.SequenceEqual(rows))
        {
            isSelecting = true;
            try
            {
                HashSet<T> wanted = rows.ToHashSet();
                if (!before.All(wanted.Contains))
                {
                    list.SelectedItems.Clear();
                }

                int at = 0, start = -1;
                foreach (T row in listed().ToList())
                {
                    bool isWanted = wanted.Contains(row);
                    if (isWanted && start < 0)
                    {
                        start = at;
                    }
                    else if (!isWanted && start >= 0)
                    {
                        list.SelectRange(new ItemIndexRange(start, (uint)(at - start)));
                        start = -1;
                    }

                    at++;
                }

                if (start >= 0)
                {
                    list.SelectRange(new ItemIndexRange(start, (uint)(at - start)));
                }
            }
            finally
            {
                isSelecting = false;
            }
        }

        Changed?.Invoke(rows);
    }

    // Scroll position ----------------------------------------------------------

    private ScrollViewer? scroller;
    private double wantedOffset;
    private double? offsetSet;
    private bool isScrollNoted;

    /// <summary>
    /// Filling the list again takes it to its top. A filter can leave too few
    /// rows for the position, which then comes back with the rows, unless the
    /// user has scrolled since.
    /// </summary>
    private void NoteScrollPosition()
    {
        scroller ??= Scroller(list);
        if (scroller is not null && !isScrollNoted && scroller.VerticalOffset != offsetSet)
        {
            wantedOffset = scroller.VerticalOffset;
        }

        isScrollNoted = scroller is not null;
    }

    private void RestoreScrollPosition()
    {
        if (isScrollNoted)
        {
            isScrollNoted = false;
            list.UpdateLayout();
            offsetSet = Math.Min(wantedOffset, scroller!.ScrollableHeight);
            scroller.ChangeView(null, offsetSet, null, disableAnimation: true);
        }
    }

    private static ScrollViewer? Scroller(DependencyObject at)
    {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(at); i++)
        {
            DependencyObject child = VisualTreeHelper.GetChild(at, i);
            if ((child as ScrollViewer ?? Scroller(child)) is { } found)
            {
                return found;
            }
        }

        return null;
    }
}
