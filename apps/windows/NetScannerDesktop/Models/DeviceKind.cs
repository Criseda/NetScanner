namespace NetScannerDesktop.Models;

/// <summary>
/// Words and icons for the kinds of device the engine tells apart
/// (<c>host_detail.kind</c>). The engine keeps the ids stable; the words are
/// those of the macOS app. An id this build does not know yet is shown
/// capitalised, with the icon of an unknown device.
/// </summary>
public static class DeviceKind
{
    public const string Unknown = "Unknown device";

    public static string LabelFor(string? kind) => kind switch
    {
        null or "" => Unknown,
        "router" => "Router",
        "tv" => "TV",
        "speaker" => "Speaker",
        "console" => "Game console",
        "camera" => "Camera",
        "nas" => "Network storage",
        "computer" => "Computer",
        "tablet" => "Tablet",
        "phone" => "Phone",
        "printer" => "Printer",
        "home" => "Smart home",
        _ => char.ToUpperInvariant(kind[0]) + kind[1..],
    };

    /// <summary>
    /// From Segoe Fluent Icons. All of them are in the older Segoe MDL2 Assets
    /// of Windows 10 as well.
    /// </summary>
    public static string GlyphFor(string? kind) => kind switch
    {
        "router" => "\uE701", // Wifi
        "tv" => "\uE7F4", // TVMonitor
        "speaker" => "\uE7F5", // Speakers
        "console" => "\uE7FC", // Game
        "camera" => "\uE714", // Video
        "nas" => "\uE8CE", // MapDrive
        "computer" => "\uE977", // PC1
        "tablet" => "\uE70A", // TabletMode
        "phone" => "\uE8EA", // CellPhone
        "printer" => "\uE749", // Print
        "home" => "\uE80F", // Home
        _ => "\uE9CE", // Unknown
    };

    /// <summary>This PC, whatever kind the engine takes it for.</summary>
    public const string ThisPcLabel = "This PC";

    public const string ThisPcGlyph = "\uE7F8"; // DeviceLaptopNoPic
}
