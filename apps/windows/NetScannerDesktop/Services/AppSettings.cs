using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace NetScannerDesktop.Services;

/// <summary>
/// App settings (last-used form values, MRU lists, preferences) in one
/// JSON file: %LOCALAPPDATA%\NetScanner\settings.json. The same store
/// packaged and unpackaged (MSIX redirects the folder per package), so
/// there is no second copy to drift out of sync.
/// <para>
/// JsonNode keeps this reflection-free, which keeps it safe under
/// trimming. Writes go to a temp file first, so a crash mid-write never
/// corrupts the settings.
/// </para>
/// </summary>
public static class AppSettings
{
    private const int MaxRecent = 8;

    private static readonly object Sync = new();
    private static JsonObject? values;

    /// <summary>Overridable for tests.</summary>
    internal static string FilePath { get; set; } = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "NetScanner",
        "settings.json");

    private static JsonObject Values
    {
        get
        {
            lock (Sync)
            {
                return values ??= Load();
            }
        }
    }

    private static JsonObject Load()
    {
        // Unreadable settings fall back to defaults rather than blocking startup.
        if (ReadFile() is { } loaded)
        {
            return loaded;
        }

        JsonObject fresh = ImportPackagedSettings();
        if (fresh.Count > 0)
        {
            Save(fresh);
        }

        return fresh;
    }

    private static JsonObject? ReadFile()
    {
        try
        {
            return File.Exists(FilePath) ? JsonNode.Parse(File.ReadAllText(FilePath)) as JsonObject : null;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>
    /// Earlier builds also wrote ApplicationData LocalSettings when
    /// packaged. Carry those over once, the first time the file is created.
    /// </summary>
    private static JsonObject ImportPackagedSettings()
    {
        var imported = new JsonObject();
        try
        {
            foreach (KeyValuePair<string, object> pair in Windows.Storage.ApplicationData.Current.LocalSettings.Values)
            {
                JsonNode? node = pair.Value switch
                {
                    string s => JsonValue.Create(s),
                    bool b => JsonValue.Create(b),
                    int i => JsonValue.Create(i),
                    _ => null,
                };
                if (node is not null)
                {
                    imported[pair.Key] = node;
                }
            }
        }
        catch
        {
            // No package identity (unpackaged): nothing to import.
        }

        return imported;
    }

    private static void Save(JsonObject snapshot)
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            string temp = FilePath + ".tmp";
            File.WriteAllText(temp, snapshot.ToJsonString(new JsonSerializerOptions { WriteIndented = true }));
            File.Move(temp, FilePath, overwrite: true);
        }
        catch
        {
            // Persistence is best-effort; the in-memory value still applies.
        }
    }

    private static T Get<T>(string key, T defaultValue)
    {
        lock (Sync)
        {
            try
            {
                return Values[key] is JsonValue value && value.TryGetValue(out T? result) ? result : defaultValue;
            }
            catch
            {
                return defaultValue;
            }
        }
    }

    private static void Set(string key, JsonNode node)
    {
        lock (Sync)
        {
            // The app can be open twice. What the other window has changed
            // since must not go back to what it was when this one opened.
            values = ReadFile() ?? Values;
            values[key] = node;
            Save(values);
        }
    }

    public static string GetString(string key, string defaultValue = "") => Get(key, defaultValue);

    public static void SetString(string key, string value) => Set(key, JsonValue.Create(value));

    public static bool GetBool(string key, bool defaultValue = false) => Get(key, defaultValue);

    public static void SetBool(string key, bool value) => Set(key, JsonValue.Create(value));

    public static int GetInt(string key, int defaultValue = 0) => Get(key, defaultValue);

    public static void SetInt(string key, int value) => Set(key, JsonValue.Create(value));

    public static IReadOnlyList<string> GetRecent(string key)
    {
        string raw = GetString(key);
        return string.IsNullOrWhiteSpace(raw)
            ? Array.Empty<string>()
            : raw.Split('|', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries);
    }

    public static void PushRecent(string key, string value)
    {
        if (string.IsNullOrWhiteSpace(value))
        {
            return;
        }

        string item = value.Trim();
        var list = GetRecent(key).Where(s => !s.Equals(item, StringComparison.OrdinalIgnoreCase)).ToList();
        list.Insert(0, item);
        SetString(key, string.Join("|", list.Take(MaxRecent)));
    }

    /// <summary>
    /// Clears port timeouts saved as 500, once. Up to v1.1 that was the
    /// prefilled default and every scan saved it, but from engine v1.5 an
    /// explicit <c>--timeout 500</c> turns off the learned wait, so a
    /// leftover default would keep scans slow forever. 500 was also what
    /// older engines did with no flag, so clearing it changes nothing there.
    /// </summary>
    public static void MigrateDefaultTimeouts()
    {
        if (GetBool(MigratedAutoTimeout))
        {
            return;
        }

        foreach (string key in new[] { PortTimeout, DefaultTimeout })
        {
            if (GetString(key).Trim() == "500")
            {
                SetString(key, string.Empty);
            }
        }

        SetBool(MigratedAutoTimeout, true);
    }

    // Well-known keys -----------------------------------------------------

    public const string DiscoverySubnet = "discovery.subnet";
    public const string DiscoverySubnetAttached = "discovery.subnetAttached"; // was it this computer's own network?
    public const string DiscoveryUsePing = "discovery.usePing";
    public const string DiscoveryResolve = "discovery.resolve";
    public const string DiscoveryShowDetails = "discovery.showDetails";
    public const string DiscoveryRescanAtLaunch = "discovery.rescanAtLaunch";
    public const string DiscoveryRecent = "discovery.recent";
    public const string DiscoveryColumns = "discovery.columns";

    public const string PortIp = "ports.ip";
    public const string PortRange = "ports.range";
    public const string PortTimeout = "ports.timeout";
    public const string PortRecent = "ports.recent";
    public const string PortColumns = "ports.columns";

    public const string DefaultPortRange = "defaults.portRange";
    public const string DefaultTimeout = "defaults.timeoutMs";
    public const string MigratedAutoTimeout = "defaults.migratedAutoTimeout";

    public const string AppTheme = "app.theme"; // 0=default, 1=light, 2=dark
    public const string WindowPlacement = "app.windowPlacement";
    public const string SeenTeachingTip = "app.seenTeachingTip";
}
