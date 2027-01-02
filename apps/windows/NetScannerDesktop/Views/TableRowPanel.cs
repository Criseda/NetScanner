using System;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Services;
using Windows.Foundation;

namespace NetScannerDesktop.Views;

/// <summary>
/// One row of a results table. Grid.Column says which column a cell is in.
/// Not a Grid, whose widths cannot follow those of another and which keeps
/// the space beside a hidden column.
/// <para>
/// It hides the cells of a hidden column itself, so such a cell cannot bind its
/// own Visibility: put it in a Grid.
/// </para>
/// </summary>
public partial class TableRowPanel : Panel
{
    private TableColumns? columns;

    public TableRowPanel()
    {
        // Rows come and go while the list scrolls, and the columns outlive them.
        Loaded += (_, _) =>
        {
            if (columns is not null)
            {
                columns.Changed -= Update;
                columns.Changed += Update;
                Update();
            }
        };
        Unloaded += (_, _) =>
        {
            if (columns is not null)
            {
                columns.Changed -= Update;
            }
        };
    }

    public TableColumns? Columns
    {
        get => columns;
        set
        {
            if (columns != value)
            {
                columns = value;
                Update();
            }
        }
    }

    /// <summary>How wide the column has to be to show this cell in full.</summary>
    public double FitWidth(int column)
    {
        double width = 0;
        foreach (UIElement child in Children)
        {
            if (IsCell(child) && Grid.GetColumn((FrameworkElement)child) == column)
            {
                child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
                width = Math.Max(width, child.DesiredSize.Width);
            }
        }

        InvalidateMeasure();
        return Math.Ceiling(width);
    }

    protected virtual bool IsCell(UIElement child) => true;

    protected virtual void Update()
    {
        foreach (UIElement child in Children)
        {
            // The other cells can say themselves whether they show.
            if (columns is not null && IsCell(child) && Grid.GetColumn((FrameworkElement)child) is var column &&
                columns.Columns[column].CanBeHidden)
            {
                child.Visibility = columns.IsShown(column) ? Visibility.Visible : Visibility.Collapsed;
            }
        }

        InvalidateMeasure();
        InvalidateArrange();
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        double height = 0;
        foreach (UIElement child in Children)
        {
            if (IsCell(child))
            {
                child.Measure(new Size(WidthOf(child), availableSize.Height));
                height = Math.Max(height, child.DesiredSize.Height);
            }
        }

        return new Size(columns is null ? 0 : columns.TableWidth - TableColumns.SidePadding, height);
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        foreach (UIElement child in Children)
        {
            if (IsCell(child))
            {
                double left = columns?.Left(Grid.GetColumn((FrameworkElement)child)) ?? 0;
                child.Arrange(new Rect(left, 0, WidthOf(child), finalSize.Height));
            }
        }

        return finalSize;
    }

    private double WidthOf(UIElement child) => columns?.Widths[Grid.GetColumn((FrameworkElement)child)] ?? 0;
}
