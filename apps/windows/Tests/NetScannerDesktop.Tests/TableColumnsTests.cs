using System.Linq;
using NetScannerDesktop.Services;
using Xunit;

namespace NetScannerDesktop.Tests;

public class TableColumnsTests
{
    private const int A = 1, B = 2, C = 3;

    /// <summary>"b" and "c" stretch. Without more room: 24 + 20 + 50 + 100 + 200 + 3 × 10 = 424.</summary>
    private static TableColumns Table(double viewport = 0)
    {
        var table = new TableColumns(
            new("icon", null, 20),
            new("a", "A", 50),
            new("b", "B", 100, Stretches: true, CanHide: false),
            new("c", "C", 200, Stretches: true));
        table.SetViewport(viewport);
        return table;
    }

    [Theory]
    [InlineData(960)]
    [InlineData(1400)]
    public void TheDevicesFillTheWindow(double viewport) => Fills(TableColumns.ForDevices(), viewport, least: 960);

    [Theory]
    [InlineData(800)]
    [InlineData(1400)]
    public void ThePortsFillTheWindow(double viewport) => Fills(TableColumns.ForPorts(), viewport, least: 800);

    private static void Fills(TableColumns table, double viewport, double least)
    {
        Assert.Equal(least, table.TableWidth);
        table.SetViewport(viewport);
        Assert.Equal(viewport, table.TableWidth);
        int last = table.Widths.Count - 1;
        Assert.Equal(viewport, TableColumns.SidePadding + table.Left(last) + table.Widths[last], 6);
    }

    [Fact]
    public void ColumnsThatStretchShareTheRoomThatIsLeft()
    {
        Assert.Equal([20, 50, 100, 200], Table(300).Widths); // Too narrow: it scrolls.
        Assert.Equal(424, Table(300).TableWidth);
        Assert.Equal([20, 50, 200, 400], Table(724).Widths);
    }

    [Fact]
    public void AnEdgeStaysAtTheMouse()
    {
        TableColumns table = Table(724);
        table.Resize(C, 300);
        Assert.Equal([20, 50, 200, 300], table.Widths); // "b" does not take what "c" gives up.
        Assert.Equal(724, table.TableWidth);

        table = Table(724);
        table.Resize(A, 80);
        Assert.Equal(80, table.Widths[A]);
        Assert.Equal(724, TableColumns.SidePadding + table.Left(C) + table.Widths[C], 6);
    }

    [Fact]
    public void AWideColumnMakesTheTableWiderThanTheWindow()
    {
        TableColumns table = Table(424);
        table.Resize(A, 150);
        Assert.Equal([20, 150, 100, 200], table.Widths);
        Assert.Equal(524, table.TableWidth);
    }

    [Fact]
    public void AWidthHasLimits()
    {
        TableColumns table = Table();
        table.Resize(A, -5);
        Assert.Equal(TableColumns.MinWidth, table.Widths[A]);
        table.Resize(A, 99999);
        Assert.Equal(TableColumns.MaxWidth, table.Widths[A]);
        table.Resize(A, double.NaN);
        Assert.Equal(TableColumns.MaxWidth, table.Widths[A]);
        table.Resize(0, 100);
        Assert.Equal(20, table.Widths[0]);
    }

    [Fact]
    public void AHiddenColumnLeavesNoGap()
    {
        TableColumns table = Table();
        table.SetShown(A, false);
        Assert.False(table.IsShown(A));
        Assert.Equal([20, 0, 100, 200], table.Widths);
        Assert.Equal(30, table.Left(B));
        Assert.Equal(364, table.TableWidth);

        table.SetShown(A, true);
        Assert.Equal(424, table.TableWidth);
    }

    [Fact]
    public void TheNameAndTheIconsCannotBeHidden()
    {
        TableColumns table = Table();
        table.SetShown(B, false);
        table.SetShown(0, false);
        Assert.True(table.IsShown(B));
        Assert.True(table.IsShown(0));
        Assert.Equal(["name"], TableColumns.ForDevices().Columns.Where(c => c.IsUsers && !c.CanBeHidden).Select(c => c.Key));
        Assert.Equal(["port"], TableColumns.ForPorts().Columns.Where(c => c.IsUsers && !c.CanBeHidden).Select(c => c.Key));
    }

    [Fact]
    public void ChangesAreSavedAndComeBack()
    {
        TableColumns table = Table(424);
        Assert.Equal(string.Empty, table.Save());
        table.Resize(A, 80);
        table.SetShown(A, false);
        table.Resize(B, 120.4);
        table.SetShown(C, false);
        Assert.Equal("a=80 hidden,b=120,c=hidden", table.Save());

        TableColumns next = Table(424);
        next.Load(table.Save());
        Assert.Equal(table.Widths, next.Widths);
        next.SetShown(A, true);
        Assert.Equal(80, next.Widths[A]);
    }

    [Theory]
    [InlineData("")]
    [InlineData("nonsense")]
    [InlineData(",,=,a,a=,=5,a==80")]
    [InlineData("new=90 hidden,A=80")]
    [InlineData("a=wide,a=-3,a=39,a=2001,a=NaN,a=1e999,a=∞")]
    [InlineData("icon=90 hidden,b=hidden")]
    public void WhatCannotBeReadStaysAsItWas(string saved)
    {
        TableColumns table = Table();
        table.Resize(A, 300);
        table.Load(saved);
        Assert.Equal([20, 50, 100, 200], table.Widths);
        Assert.Equal(string.Empty, table.Save());
    }

    [Fact]
    public void OneBadValueDoesNotLoseTheOthers()
    {
        TableColumns table = Table();
        table.Load("a=broken,b=150,c=hidden");
        Assert.Equal([20, 50, 150, 0], table.Widths);
    }

    [Fact]
    public void ResetBringsBackTheDefaults()
    {
        TableColumns table = Table(724);
        table.Resize(C, 90);
        table.SetShown(A, false);
        table.Reset();
        Assert.Equal([20, 50, 200, 400], table.Widths);
        Assert.Equal(string.Empty, table.Save());
    }

    [Fact]
    public void ItSaysWhenSomethingChanged()
    {
        TableColumns table = Table(724);
        int changes = 0;
        table.Changed += () => changes++;
        table.SetViewport(724);
        table.SetShown(A, true);
        Assert.Equal(0, changes);
        table.SetShown(A, false);
        table.SetViewport(800);
        Assert.Equal(2, changes);
    }
}
