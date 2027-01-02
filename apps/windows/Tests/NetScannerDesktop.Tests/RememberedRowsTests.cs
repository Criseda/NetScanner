using System;
using System.Collections.Generic;
using System.Linq;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class RememberedRowsTests
{
    /// <summary>A class and not a record: two scans make two rows of the same device.</summary>
    private sealed class Row(string address)
    {
        public string Address => address;

        public override string ToString() => address;
    }

    private static readonly Row A = new("a"), B = new("b"), C = new("c"), D = new("d");
    private static readonly Row[] All = [A, B, C, D];

    private static IReadOnlyList<Row> Restore(RememberedRows<Row> rows, params Row[] listed) =>
        rows.Restore(listed, row => row.Address, (_, same) => same.FirstOrDefault());

    private static RememberedRows<Row> Selected(params Row[] selected)
    {
        var rows = new RememberedRows<Row>();
        rows.Set(selected);
        return rows;
    }

    [Fact]
    public void AClickMakesANewSelection()
    {
        RememberedRows<Row> rows = Selected(A, B);
        Assert.True(rows.Change([C], [C], [A, B], All, isCtrlDown: false));
        Assert.Equal([C], rows.Rows);
    }

    [Fact]
    public void CtrlTakesOneRowOut()
    {
        RememberedRows<Row> rows = Selected(A, B);
        Assert.True(rows.Change([A], [], [B], All, isCtrlDown: true));
        Assert.Equal([A], rows.Rows);

        Assert.True(rows.Change([], [], [A], All, isCtrlDown: true));
        Assert.Empty(rows.Rows);
    }

    [Fact]
    public void ARowThatMovesStaysSelected()
    {
        RememberedRows<Row> rows = Selected(A, B);
        rows.Lose([B]);

        // The list reports it when the row is back already.
        Assert.False(rows.Change([A], [], [B], All, isCtrlDown: false));
        Assert.Equal([A, B], Restore(rows, All));
    }

    [Fact]
    public void ARowThatIsNotListedWasNotTakenOutByTheUser()
    {
        RememberedRows<Row> rows = Selected(A, B);
        Assert.False(rows.Change([A], [], [B], [A, C], isCtrlDown: true));
        Assert.Equal([A, B], rows.Rows);
    }

    [Fact]
    public void AnEmptySelectionWithoutCtrlIsTheLists()
    {
        RememberedRows<Row> rows = Selected(A);
        Assert.False(rows.Change([], [], [A], All, isCtrlDown: false));
        Assert.Equal([A], Restore(rows, All));
    }

    [Fact]
    public void CtrlKeepsTheRowsThatAreMoving()
    {
        RememberedRows<Row> rows = Selected(A, B);
        rows.Lose([B]);
        Assert.True(rows.Change([A, C], [C], [], All, isCtrlDown: true));
        Assert.Equal([A, B, C], Restore(rows, All));

        rows.Lose([B]);
        Assert.True(rows.Change([D], [D], [A, C], All, isCtrlDown: false));
        Assert.Equal([D], Restore(rows, All));
    }

    [Fact]
    public void ARowThatMovedBeforeItWasSelectedCanBeTakenOutAgain()
    {
        RememberedRows<Row> rows = Selected(A);
        rows.Lose([B, C]); // Not selected, so nothing has to be restored after it.
        Assert.True(rows.Change([A, B, C], [B, C], [], All, isCtrlDown: true));
        Assert.True(rows.Change([A, B], [], [C], All, isCtrlDown: true)); // Ctrl+click
        Assert.Equal([A, B], Restore(rows, All));

        rows.Lose([C]);
        Assert.True(rows.Change([A, B, C], [C], [], All, isCtrlDown: false));
        Assert.True(rows.Change([A, B], [], [C], All, isCtrlDown: false)); // Shift+arrow
        Assert.Equal([A, B], Restore(rows, All));
    }

    [Fact]
    public void AFilterHidesThemAndBringsThemBack()
    {
        RememberedRows<Row> rows = Selected(A, C);
        rows.LoseAll();
        Assert.Equal([C], Restore(rows, C, D));
        rows.LoseAll();
        Assert.Empty(Restore(rows));
        rows.LoseAll();
        Assert.Equal([C, A], Restore(rows, D, C, B, A)); // In the order of the list.
    }

    [Fact]
    public void AfterAFilterAClickForgetsTheHiddenOnes()
    {
        RememberedRows<Row> rows = Selected(A, C);
        rows.LoseAll();
        Assert.Equal([C], Restore(rows, C, D));
        Assert.True(rows.Change([C, D], [D], [], [C, D], isCtrlDown: true));
        Assert.Equal([C, D], Restore(rows, All));
    }

    [Fact]
    public void ANewScanFindsThemOneByOne()
    {
        RememberedRows<Row> rows = Selected(A, B);
        Row newA = new("a"), newB = new("b"), newC = new("c");
        rows.LoseAll();
        Assert.Empty(Restore(rows, newC));
        Assert.Equal([newA], Restore(rows, newA, newC));
        Assert.Equal([newA, newB], Restore(rows, newA, newB, newC));
        Assert.Equal([newA, newB], rows.Rows);
    }

    [Fact]
    public void OnlyTheRowThatIsTheSameThingIsFound()
    {
        RememberedRows<Row> rows = Selected(A);
        Assert.Empty(rows.Restore([new("a")], row => row.Address, (_, _) => null));
        Assert.Equal([A], rows.Rows);
    }
}
