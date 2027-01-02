using System;
using System.Collections.Generic;
using System.Linq;
using Microsoft.UI;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using NetScannerDesktop.Services;
using Windows.Foundation;
using Windows.System;

namespace NetScannerDesktop.Views;

/// <summary>
/// The headings of a results table. As in File Explorer, dragging the edge of
/// one changes its width, a double-click there fits it to its content, and a
/// right-click lists the columns. Ctrl+Left and Ctrl+Right do the first from
/// the keyboard, and the menu has all of it.
/// </summary>
public sealed partial class TableHeader : TableRowPanel
{
    private const double KeyStep = 16;
    private const double EdgeWidth = 12;

    /// <summary>So that a column that just fits does not run into the next one.</summary>
    private const double FitMargin = 6;

    private readonly List<ColumnEdge> edges = [];

    public TableHeader()
    {
        Background = new SolidColorBrush(Colors.Transparent); // For a right-click between two headings.
        ContextRequested += OnContextRequested;
        PreviewKeyDown += OnPreviewKeyDown;
    }

    /// <summary>Whose rows are looked at for the width that fits.</summary>
    public ListView? List { get; set; }

    /// <summary>The user is done with a change, which is to be kept.</summary>
    public event Action? Edited;

    /// <summary>Says what a screen reader cannot see.</summary>
    public Action<string>? Announce { get; set; }

    protected override bool IsCell(UIElement child) => child is not ColumnEdge;

    protected override void Update()
    {
        if (edges.Count == 0 && Columns is { } columns)
        {
            for (int i = 0; i < columns.Columns.Count; i++)
            {
                if (columns.Columns[i].IsUsers)
                {
                    AddEdge(i);
                }
            }
        }

        foreach (ColumnEdge edge in edges)
        {
            edge.Visibility = Columns!.IsShown(edge.Column) ? Visibility.Visible : Visibility.Collapsed;
        }

        base.Update();
    }

    private void AddEdge(int column)
    {
        var edge = new ColumnEdge(column);
        double widthBefore = 0;
        edge.DragStarted += () => widthBefore = Columns!.Widths[column];
        edge.Dragged += by => Columns!.Resize(column, widthBefore + by);
        edge.DragEnded += () => Edited?.Invoke();
        edge.DoubleTapped += (_, e) =>
        {
            Fit([column]);
            e.Handled = true;
        };
        edges.Add(edge);
        Children.Add(edge);
    }

    protected override Size MeasureOverride(Size availableSize)
    {
        Size size = base.MeasureOverride(availableSize);
        foreach (ColumnEdge edge in edges)
        {
            edge.Measure(new Size(EdgeWidth, size.Height));
        }

        return size;
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        foreach (ColumnEdge edge in edges)
        {
            // In the middle of the gap. The next heading starts before its column, to have its text above that of the rows.
            double right = Columns!.Left(edge.Column) + Columns.Widths[edge.Column];
            edge.Arrange(new Rect(right + 2 - (EdgeWidth / 2), 0, EdgeWidth, finalSize.Height));
        }

        return base.ArrangeOverride(finalSize);
    }

    // Commands -----------------------------------------------------------------

    private IEnumerable<int> ShownColumns =>
        Enumerable.Range(0, Columns!.Columns.Count).Where(i => Columns!.Columns[i].IsUsers && Columns!.IsShown(i));

    /// <summary>As wide as the heading and the rows that are on screen or close to it.</summary>
    private void Fit(IEnumerable<int> columns)
    {
        List<TableRowPanel> rows = [this];
        if (List is { ItemsPanelRoot: { } panel } list)
        {
            rows.AddRange(panel.Children.OfType<ListViewItem>()
                .Where(item => list.ItemFromContainer(item) is not null) // Or it waits to be used again.
                .Select(item => (item.ContentTemplateRoot as Border)?.Child)
                .OfType<TableRowPanel>());
        }

        foreach ((int column, double width) in columns.Select(c => (c, rows.Max(row => row.FitWidth(c)))).ToList())
        {
            Columns!.Resize(column, width + FitMargin);
        }

        Edited?.Invoke();
    }

    private void ResizeBy(int column, double by)
    {
        Columns!.Resize(column, Columns.Widths[column] + by);
        Edited?.Invoke();
        Announce?.Invoke($"{Columns.Columns[column].Heading}, {Columns.Widths[column]:N0} wide");
    }

    private void OnPreviewKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key is VirtualKey.Left or VirtualKey.Right && PageHelpers.IsDown(VirtualKey.Control) &&
            HeadingAt(e.OriginalSource) is { } heading)
        {
            ResizeBy(Grid.GetColumn(heading), e.Key == VirtualKey.Left ? -KeyStep : KeyStep);
            e.Handled = true;
        }
    }

    private FrameworkElement? HeadingAt(object source)
    {
        var at = source as DependencyObject;
        while (at is not null && VisualTreeHelper.GetParent(at) != this)
        {
            at = VisualTreeHelper.GetParent(at);
        }

        return at as FrameworkElement;
    }

    private void OnContextRequested(UIElement sender, ContextRequestedEventArgs e)
    {
        FrameworkElement? heading = HeadingAt(e.OriginalSource);
        int? column = heading is ColumnEdge edge ? edge.Column : heading is null ? null : Grid.GetColumn(heading);
        bool isFromMouse = e.TryGetPosition(this, out Point at);
        MenuFlyout menu = Menu(column);

        // Its heading may be gone with its column, and the keyboard with it.
        menu.Closed += (_, _) =>
        {
            if (heading is { Visibility: Visibility.Collapsed })
            {
                Children.OfType<Button>().FirstOrDefault(button => button.Visibility == Visibility.Visible)
                    ?.Focus(isFromMouse ? FocusState.Programmatic : FocusState.Keyboard);
            }
        };

        if (isFromMouse)
        {
            menu.ShowAt(this, new FlyoutShowOptions { Position = at });
        }
        else
        {
            menu.ShowAt(heading ?? this, new FlyoutShowOptions { Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft });
        }

        e.Handled = true;
    }

    private MenuFlyout Menu(int? column)
    {
        var menu = new MenuFlyout();
        void Add(string text, Action action, string? keys = null)
        {
            var item = new MenuFlyoutItem { Text = text, KeyboardAcceleratorTextOverride = keys ?? string.Empty };
            item.Click += (_, _) => action();
            menu.Items.Add(item);
        }

        if (column is { } c)
        {
            Add("Size column to fit", () => Fit([c]));
        }

        Add("Size all columns to fit", () => Fit(ShownColumns));
        if (column is { } one)
        {
            Add("Make column wider", () => ResizeBy(one, KeyStep), "Ctrl+Right");
            Add("Make column narrower", () => ResizeBy(one, -KeyStep), "Ctrl+Left");
        }

        menu.Items.Add(new MenuFlyoutSeparator());
        for (int i = 0; i < Columns!.Columns.Count; i++)
        {
            int index = i;
            TableColumn entry = Columns.Columns[i];
            if (entry.IsUsers)
            {
                var toggle = new ToggleMenuFlyoutItem
                {
                    Text = entry.Heading, IsChecked = Columns.IsShown(i), IsEnabled = entry.CanBeHidden,
                };
                toggle.Click += (_, _) =>
                {
                    Columns.SetShown(index, toggle.IsChecked);
                    Edited?.Invoke();
                };
                menu.Items.Add(toggle);
            }
        }

        menu.Items.Add(new MenuFlyoutSeparator());
        Add("Reset columns", () =>
        {
            Columns.Reset();
            Edited?.Invoke();
        });
        return menu;
    }

    /// <summary>
    /// The edge of a heading, to drag. Not for the keyboard or a screen reader,
    /// which have the heading.
    /// </summary>
    private sealed partial class ColumnEdge : Grid
    {
        /// <summary>Less is a click with an unsteady hand.</summary>
        private const double MinDrag = 2;

        private double? startedAt;
        private bool hasMoved;

        public ColumnEdge(int column)
        {
            Column = column;
            Background = new SolidColorBrush(Colors.Transparent);
            ProtectedCursor = InputSystemCursor.Create(InputSystemCursorShape.SizeWestEast);
            ManipulationMode = ManipulationModes.None; // Or a finger would scroll the table.
            Children.Add(new Border
            {
                Width = 1,
                Height = 16,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Style = (Style)Application.Current.Resources["TableColumnEdgeStyle"],
            });

            PointerPressed += (_, e) =>
            {
                if (e.GetCurrentPoint(this).Properties.IsLeftButtonPressed && CapturePointer(e.Pointer))
                {
                    startedAt = XOf(e);
                    DragStarted?.Invoke();
                    e.Handled = true;
                }
            };
            PointerMoved += (_, e) =>
            {
                if (startedAt is { } start && XOf(e) is var x && (hasMoved || Math.Abs(x - start) >= MinDrag))
                {
                    hasMoved = true;
                    Dragged?.Invoke(x - start);
                }
            };
            PointerReleased += (_, e) => ReleasePointerCapture(e.Pointer);
            DoubleTapped += (_, _) => startedAt = null;
            PointerCaptureLost += (_, _) =>
            {
                startedAt = null;
                if (hasMoved)
                {
                    hasMoved = false;
                    DragEnded?.Invoke();
                }
            };
        }

        public int Column { get; }

        public event Action? DragStarted;

        /// <summary>How far from where the drag started.</summary>
        public event Action<double>? Dragged;

        public event Action? DragEnded;

        /// <summary>In the window. In the table it changes while that gets narrower and scrolls back.</summary>
        private static double XOf(PointerRoutedEventArgs e) => e.GetCurrentPoint(null).Position.X;
    }
}
