using System;
using System.Collections.Generic;
using System.Linq;

namespace NetScannerDesktop.Services;

/// <summary>
/// The rows that the user selected in a table. A list forgets its selection
/// for each row that leaves it, also when that row only moves, and all of it
/// when it is sorted, filtered or filled again. This tells that apart from
/// what the user does, and knows what to select again.
/// </summary>
public sealed class RememberedRows<T> where T : class
{
    private List<T> rows = [];
    private readonly HashSet<T> lost = [];

    /// <summary>Selected, also if not listed at the moment.</summary>
    public IReadOnlyList<T> Rows => rows;

    public void Set(IEnumerable<T> selected)
    {
        rows = selected.ToList();
        lost.Clear();
    }

    /// <summary>The list took these rows out. They may be back in a moment.</summary>
    public void Lose(IEnumerable<T> removed) => lost.UnionWith(removed);

    public void LoseAll() => lost.UnionWith(rows);

    /// <summary>
    /// What to do with a change of the selection in the list. True when it was
    /// the user's, whose selection this now is.
    /// </summary>
    /// <param name="selected">What the list has selected now.</param>
    /// <param name="listed">Every row in the list.</param>
    /// <param name="isCtrlDown">Ctrl changes the selection, where a click without it makes a new one.</param>
    public bool Change(
        IReadOnlyCollection<T> selected, IEnumerable<T> added, IEnumerable<T> removed, IEnumerable<T> listed, bool isCtrlDown)
    {
        if (selected.Count == 0 && !isCtrlDown)
        {
            return false; // Nobody can take the last row out without Ctrl.
        }

        HashSet<T> now = selected.ToHashSet();
        lost.ExceptWith(now); // One that moved before it was selected can be taken out again.
        List<T> gone = removed.Where(row => !now.Contains(row) && !lost.Contains(row)).ToList();
        if (!added.Any() && (gone.Count == 0 || !listed.Any(gone.Contains)))
        {
            return false;
        }

        // Ctrl adds to a selection of which rows may just be moving.
        rows = now.Concat(isCtrlDown ? rows.Where(row => lost.Contains(row) && !now.Contains(row)) : []).ToList();
        return true;
    }

    /// <summary>
    /// The listed rows that are to be selected, in the order of the list. A
    /// row that is not listed stays remembered: the filter can hide it, or a
    /// scan can still find it.
    /// </summary>
    /// <param name="key">What the same thing has in common in two scans, each of which makes its own rows.</param>
    /// <param name="find">Which of the rows with the same key it is; null when none.</param>
    public IReadOnlyList<T> Restore(IReadOnlyList<T> listed, Func<T, string> key, Func<T, IEnumerable<T>, T?> find)
    {
        lost.Clear();
        if (rows.Count == 0)
        {
            return [];
        }

        HashSet<T> there = listed.ToHashSet();
        if (!rows.TrueForAll(there.Contains))
        {
            ILookup<string, T> byKey = listed.ToLookup(key);
            rows = rows.Select(row => there.Contains(row) ? row : find(row, byKey[key(row)]) ?? row).Distinct().ToList();
        }

        HashSet<T> wanted = rows.ToHashSet();
        return listed.Where(wanted.Contains).ToList();
    }
}
