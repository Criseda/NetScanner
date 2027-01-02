using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace NetScannerDesktop.Services;

/// <summary>A column of a results table.</summary>
/// <param name="Key">What the settings call it. Never rename one.</param>
/// <param name="Heading">As in the table; null for one without, such as the icons, which is not for the user to change.</param>
/// <param name="DefaultWidth">Also the least it gets while it stretches.</param>
/// <param name="Stretches">It takes its share of the room that is left, until the user gives it a width.</param>
public sealed record TableColumn(string Key, string? Heading, double DefaultWidth, bool Stretches = false, bool CanHide = true)
{
    public bool IsUsers => Heading is not null;

    public bool CanBeHidden => IsUsers && CanHide;
}

/// <summary>
/// The widths of the columns of a results table, and which of them show. The
/// headings and every row use the same object, so they always line up.
/// </summary>
public sealed class TableColumns
{
    /// <summary>Between two columns.</summary>
    public const double Spacing = 10;

    /// <summary>Left and right of the columns, as TableRowPadding in App.xaml.</summary>
    public const double SidePadding = 24;

    /// <summary>What the user can make of a column.</summary>
    public const double MinWidth = 40, MaxWidth = 2000;

    private readonly TableColumn[] columns;
    private readonly double?[] userWidths;
    private readonly bool[] hidden;
    private double[] widths;
    private double viewport;

    public TableColumns(params TableColumn[] columns)
    {
        this.columns = columns;
        userWidths = new double?[columns.Length];
        hidden = new bool[columns.Length];
        widths = new double[columns.Length];
        Arrange();
    }

    public static TableColumns ForDevices() => new(
        new("icon", null, 20),
        new("name", "Name", 137, Stretches: true, CanHide: false),
        new("ip", "IP address", 120),
        new("vendor", "Manufacturer", 110, Stretches: true),
        new("mac", "MAC address", 136),
        new("source", "Found via", 68),
        new("ports", "Open ports", 101, Stretches: true),
        new("found", "Found at", 72),
        new("action", null, 92));

    public static TableColumns ForPorts() => new(
        new("port", "Port", 64, CanHide: false),
        new("service", "Service", 118, Stretches: true),
        new("category", "Category", 124),
        new("iana", "IANA name", 140),
        new("description", "Description", 216, Stretches: true),
        new("action", null, 64));

    public IReadOnlyList<TableColumn> Columns => columns;

    /// <summary>Of each column as it shows now; 0 for a hidden one.</summary>
    public IReadOnlyList<double> Widths => widths;

    /// <summary>At least as wide as the room there is. With more than fits, the table scrolls sideways.</summary>
    public double TableWidth { get; private set; }

    public bool IsShown(int column) => !hidden[column];

    /// <summary>The widths are others, or other columns show.</summary>
    public event Action? Changed;

    /// <summary>Where the column starts, from the first one on.</summary>
    public double Left(int column)
    {
        double left = 0;
        for (int i = 0; i < column; i++)
        {
            left += hidden[i] ? 0 : widths[i] + Spacing;
        }

        return left;
    }

    public void SetViewport(double width)
    {
        viewport = width;
        Update();
    }

    /// <summary>
    /// Gives a column a width of its own. Those left of it keep the one they
    /// have from then on, or its edge would move away from the mouse; those
    /// right of it still share what is left.
    /// </summary>
    public void Resize(int column, double width)
    {
        if (!columns[column].IsUsers || hidden[column] || !double.IsFinite(width))
        {
            return;
        }

        for (int i = 0; i < column; i++)
        {
            if (columns[i].Stretches && !hidden[i])
            {
                userWidths[i] ??= Clamp(widths[i]);
            }
        }

        userWidths[column] = Clamp(width);
        Update();
    }

    public void SetShown(int column, bool isShown)
    {
        if (columns[column].CanBeHidden)
        {
            hidden[column] = !isShown;
            Update();
        }
    }

    public void Reset()
    {
        Array.Clear(userWidths);
        Array.Clear(hidden);
        Update();
    }

    /// <summary>
    /// What the user has changed, for the settings: "name=210,mac=hidden,ip=90 hidden".
    /// Empty without changes, so that a later version can have other defaults.
    /// </summary>
    public string Save() => string.Join(',', columns.Select((column, i) => (column.Key, Value: string.Join(' ', new[]
    {
        userWidths[i]?.ToString(CultureInfo.InvariantCulture), hidden[i] ? "hidden" : null,
    }.OfType<string>()))).Where(entry => entry.Value.Length > 0).Select(entry => $"{entry.Key}={entry.Value}"));

    /// <summary>Takes over what <see cref="Save"/> gave. What it does not know or is not possible stays as it is by default.</summary>
    public void Load(string saved)
    {
        Array.Clear(userWidths);
        Array.Clear(hidden);
        foreach (string entry in saved.Split(','))
        {
            string[] parts = entry.Split('=');
            int column = Array.FindIndex(columns, c => c.IsUsers && c.Key == parts[0].Trim());
            if (column < 0 || parts.Length != 2)
            {
                continue;
            }

            foreach (string value in parts[1].Split(' ', StringSplitOptions.RemoveEmptyEntries))
            {
                if (value == "hidden")
                {
                    hidden[column] = columns[column].CanBeHidden;
                }
                else if (double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out double width) &&
                    width is >= MinWidth and <= MaxWidth)
                {
                    userWidths[column] = width;
                }
            }
        }

        Update();
    }

    private static double Clamp(double width) => Math.Round(Math.Clamp(width, MinWidth, MaxWidth));

    private void Update()
    {
        double[] before = widths;
        double tableBefore = TableWidth;
        Arrange();
        if (TableWidth != tableBefore || !widths.SequenceEqual(before))
        {
            Changed?.Invoke();
        }
    }

    private void Arrange()
    {
        widths = columns.Select((column, i) => hidden[i] ? 0 : userWidths[i] ?? column.DefaultWidth).ToArray();
        int shown = hidden.Count(isHidden => !isHidden);
        double least = SidePadding + widths.Sum() + (Spacing * (shown - 1));
        TableWidth = Math.Max(least, viewport);

        // In proportion to the default widths, which are also the least, so nobody gets less.
        bool Shares(int i) => columns[i].Stretches && !hidden[i] && userWidths[i] is null;
        double all = columns.Where((_, i) => Shares(i)).Sum(column => column.DefaultWidth);
        for (int i = 0; i < columns.Length; i++)
        {
            if (Shares(i))
            {
                widths[i] += (TableWidth - least) * columns[i].DefaultWidth / all;
            }
        }
    }
}
