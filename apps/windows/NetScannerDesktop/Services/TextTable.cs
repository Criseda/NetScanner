using System;
using System.Collections.Generic;
using System.Linq;

namespace NetScannerDesktop.Services;

/// <summary>
/// "Copy > Everything (as a table)": a heading and one line per row, with
/// tabs between, so that it pastes into the cells of a spreadsheet and still
/// reads well in a note. The same as in the macOS app.
/// </summary>
public static class TextTable
{
    /// <summary>"Copy names" and its like: one value per line.</summary>
    public static string Column(IEnumerable<string> values) => string.Join(Environment.NewLine, values.Select(Cell));

    /// <summary>
    /// A value as one cell of copied rows, which may be pasted into a
    /// spreadsheet: never a formula, and never more than one line or cell.
    /// </summary>
    private static string Cell(string value) =>
        Csv.WithoutFormula(value).ReplaceLineEndings(" ").Replace('\t', ' ');

    public static string Format(string[] header, IEnumerable<string[]> rows) =>
        string.Join(Environment.NewLine, rows.Prepend(header).Select(row => string.Join('\t', row.Select(Cell))));
}
