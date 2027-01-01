using System;
using System.Globalization;
using System.Linq;

namespace NetScannerDesktop.Models;

/// <summary>A rectangle on the desktop, in physical pixels.</summary>
public readonly record struct ScreenArea(int X, int Y, int Width, int Height);

/// <summary>
/// Where the window was when the app closed. The position is in physical
/// pixels, as Windows places monitors. The size is in logical ones, so that
/// the window holds as much as before when the scaling has changed.
/// </summary>
public sealed record WindowPlacement(int X, int Y, int Width, int Height, bool IsMaximized)
{
    /// <summary>
    /// A window reaches a few invisible pixels over the edge of the screen
    /// when it stands right at it: those are its resize borders.
    /// </summary>
    private const int ResizeBorder = 8;

    /// <summary>
    /// The area for the window on a monitor: as it was, but never partly
    /// outside, because the monitor can be another or smaller one by now.
    /// </summary>
    /// <param name="workArea">The monitor without its taskbar.</param>
    /// <param name="scale">The scaling of the monitor, 1.5 for 150 %.</param>
    public ScreenArea FitTo(ScreenArea workArea, double scale)
    {
        int border = (int)Math.Ceiling(ResizeBorder * scale);
        int width = Math.Min((int)Math.Round(Width * scale), workArea.Width + 2 * border);
        int height = Math.Min((int)Math.Round(Height * scale), workArea.Height + border);
        return new ScreenArea(
            Math.Clamp(X, workArea.X - border, workArea.X + workArea.Width + border - width),
            Math.Clamp(Y, workArea.Y, workArea.Y + workArea.Height + border - height),
            width, height);
    }

    /// <summary>"120,80,1280,800,normal", for the settings file.</summary>
    public override string ToString() => string.Create(
        CultureInfo.InvariantCulture, $"{X},{Y},{Width},{Height},{(IsMaximized ? "maximized" : "normal")}");

    /// <summary>Null when nothing usable was saved.</summary>
    public static WindowPlacement? Parse(string? text)
    {
        string[] parts = (text ?? string.Empty).Split(',');
        if (parts.Length != 5)
        {
            return null;
        }

        int?[] numbers = parts.Take(4)
            .Select(p => int.TryParse(p, NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out int n) ? n : (int?)null)
            .ToArray();

        // No monitor is further away than this, and sums must not overflow.
        return numbers.All(n => n is > -100_000 and < 100_000) && numbers[2] > 0 && numbers[3] > 0
            ? new WindowPlacement(numbers[0]!.Value, numbers[1]!.Value, numbers[2]!.Value, numbers[3]!.Value, parts[4] == "maximized")
            : null;
    }
}
