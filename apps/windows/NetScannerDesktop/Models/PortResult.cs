using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.Models;

/// <summary>
/// One open TCP port, named by the engine: a display name, the service
/// IANA officially registers for the port, a description and a coarse
/// category. The list at the end of a scan has numbers only, and
/// <see cref="HasServiceData"/> tells the two apart, so an unnamed port
/// reads "Unknown" only when the engine actually looked.
/// </summary>
public sealed record PortResult(
    int Port,
    string? Service = null,
    string? Iana = null,
    string? Description = null,
    string? Category = null,
    bool HasServiceData = false)
{
    /// <summary>Service cell text: the name, "Unknown" when the engine knows nothing, blank when only the number is known.</summary>
    public string ServiceText => Service ?? (HasServiceData ? "Unknown" : string.Empty);

    /// <summary>True when there is a real name to show (the placeholder is styled differently).</summary>
    public bool HasService => Service is not null;

    public bool ShowServicePlaceholder => Service is null && HasServiceData;

    /// <summary>The port is officially registered with IANA for TCP.</summary>
    public bool IsIanaAssigned => Iana is not null;

    /// <summary>The engine looked the port up and IANA assigns nothing there.</summary>
    public bool ShowIanaUnassigned => Iana is null && HasServiceData;

    /// <summary>
    /// Description cell: blank when it only repeats a name already on the
    /// row (IANA registers many ports with their own name as description).
    /// </summary>
    public string? DescriptionText =>
        string.Equals(Description, Service, StringComparison.OrdinalIgnoreCase) ||
        string.Equals(Description, Iana, StringComparison.OrdinalIgnoreCase)
            ? null
            : Description;

    public string CategoryLabel => LabelFor(Category);

    public bool HasCategory => CategoryLabel.Length > 0;

    /// <summary>
    /// The row for screen readers: a ListView names a row after its item.
    /// Everything in the row, in its order.
    /// </summary>
    public override string ToString() => string.Join(", ", new[]
    {
        $"Port {Port}",
        Service ?? (HasServiceData ? "unknown service" : null),
        CategoryLabel,
        IsIanaAssigned ? $"IANA name {Iana}" : ShowIanaUnassigned ? "not assigned by IANA" : null,
        DescriptionText,
    }.Where(part => !string.IsNullOrEmpty(part)));

    /// <summary>Short form for summaries: "22 SSH".</summary>
    public string ShortText => Service is null ? Port.ToString() : $"{Port} {Service}";

    /// <summary>
    /// Whether "Open in browser" makes sense. The engine files a few services
    /// with a web page under what they are for, such as media: Node-RED,
    /// Jellyfin, Deluge, Home Assistant, NATS, Envoy, RabbitMQ and Plex.
    /// </summary>
    public bool IsWebPort =>
        Category == "web" || Port is 1880 or 8096 or 8112 or 8123 or 8222 or 9901 or 15672 or 32400;

    /// <summary>
    /// HTTP is only a guess on most ports: Webmin on 10000 uses HTTPS. So the
    /// menu offers that too, except on 80.
    /// </summary>
    public bool MayUseHttps => IsWebPort && WebScheme == "http" && Port != 80;

    /// <summary>The Open button for a screen reader, which reads it without its row.</summary>
    public string OpenLabel => $"Open port {Port} in the browser";

    /// <summary>Scheme for "Open in browser": HTTPS when the names say so, HTTP otherwise.</summary>
    public string WebScheme =>
        Port is 443 or 8443 ||
        (Iana?.Contains("https", StringComparison.OrdinalIgnoreCase) ?? false) ||
        (Service?.Contains("HTTPS", StringComparison.OrdinalIgnoreCase) ?? false)
            ? "https"
            : "http";

    /// <summary>"https://192.168.1.10:8443".</summary>
    public string WebAddress(string host) => $"{WebScheme}://{host}:{Port}";

    /// <summary>"Port 22, SSH", for a screen reader.</summary>
    public string SpokenText => $"Port {Port}, {Service ?? "unknown service"}";

    /// <summary>Everything searchable about the port, for the filter box.</summary>
    public bool Matches(string filter) =>
        Port.ToString().Contains(filter, StringComparison.Ordinal) ||
        (Service?.Contains(filter, StringComparison.OrdinalIgnoreCase) ?? false) ||
        (Iana?.Contains(filter, StringComparison.OrdinalIgnoreCase) ?? false) ||
        (Description?.Contains(filter, StringComparison.OrdinalIgnoreCase) ?? false) ||
        CategoryLabel.Contains(filter, StringComparison.OrdinalIgnoreCase);

    /// <summary>
    /// Display text for the engine's category ids. The engine keeps ids
    /// stable and lowercase and leaves wording to frontends; an id this
    /// build does not know yet is shown capitalised rather than hidden.
    /// </summary>
    public static string LabelFor(string? category) => category switch
    {
        null or "" => string.Empty,
        "web" => "Web",
        "remote" => "Remote access",
        "file" => "File sharing",
        "mail" => "Mail",
        "dns" => "DNS",
        "database" => "Database",
        "directory" => "Directory",
        "media" => "Media",
        "printing" => "Printing",
        "messaging" => "Messaging",
        "voip" => "Voice & video",
        "network" => "Network",
        "vpn" => "VPN",
        "proxy" => "Proxy",
        "home" => "Smart home",
        _ => char.ToUpperInvariant(category[0]) + category[1..],
    };

    /// <summary>
    /// Row "Copy > All details": one labelled line per known field, in
    /// table column order.
    /// </summary>
    public string DetailsText(string host) => string.Join(Environment.NewLine, new[]
    {
        $"Host: {host}",
        $"Port: {Port}",
        Line("Service", Service),
        Line("Category", CategoryLabel),
        Line("IANA name", Iana),
        Line("Description", DescriptionText),
    }.Where(line => line is not null));

    private static string? Line(string label, string? value) =>
        string.IsNullOrEmpty(value) ? null : $"{label}: {value}";

    /// <summary>"Copy > Everything (as a table)": under the headings of the table and a line that names the host.</summary>
    public static string FormatTable(string host, IEnumerable<PortResult> ports) =>
        $"Open ports on {host}" + Environment.NewLine + TextTable.Format(
            ["Port", "Service", "Category", "IANA name", "Description"],
            ports.Select(p => new[]
            {
                p.Port.ToString(), p.Service ?? string.Empty, p.CategoryLabel, p.Iana ?? string.Empty, p.DescriptionText ?? string.Empty,
            }));

    /// <summary>
    /// For Export. Scripts read these columns, and the macOS app is to write
    /// the same (<c>protocol/export/ports.csv</c>): only add new ones, at the end.
    /// </summary>
    public static string FormatCsv(string host, IEnumerable<PortResult> ports) => Csv.Format(
        ports.Select(p => new[]
        {
            host, p.Port.ToString(CultureInfo.InvariantCulture), p.Service ?? string.Empty,
            p.Iana ?? string.Empty, p.CategoryLabel, p.Description ?? string.Empty,
        }),
        ["ip_address", "port", "service", "iana_service", "category", "description"]);

    /// <summary>
    /// One-line summary of a host's open ports for the Discovery table:
    /// "22 SSH, 80 HTTP, 443 HTTPS, +2 more", or "None open".
    /// </summary>
    public static string Summarize(IReadOnlyCollection<PortResult> ports, int max = 3)
    {
        if (ports.Count == 0)
        {
            return "None open";
        }

        string text = string.Join(", ", ports.OrderBy(p => p.Port).Take(max).Select(p => p.ShortText));
        return ports.Count > max ? $"{text}, +{ports.Count - max} more" : text;
    }

    /// <summary>Every open port, for tooltips, filtering and export: "22 SSH, 80 HTTP, 8123 Home Assistant".</summary>
    public static string ListAll(IEnumerable<PortResult> ports) =>
        string.Join(", ", ports.OrderBy(p => p.Port).Select(p => p.ShortText));
}
