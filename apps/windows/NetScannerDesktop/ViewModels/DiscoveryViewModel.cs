using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.Linq;
using System.Net.NetworkInformation;
using System.Threading;
using System.Threading.Tasks;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml.Controls;
using NetScannerDesktop.Models;
using NetScannerDesktop.Services;

namespace NetScannerDesktop.ViewModels;

/// <summary>
/// Host discovery page: runs <c>ns -s</c> and streams live hosts.
/// Progress&lt;T&gt; callbacks are created on the UI thread so results can
/// update the lists directly without dispatcher calls.
/// </summary>
public sealed partial class DiscoveryViewModel : ScanViewModelBase
{
    private List<LocalSubnet> localSubnets = new();
    private readonly Dictionary<string, HostResult> hostsByIp = new();
    private readonly FilteredSortedView<HostResult> hostView = new(ByIp, new HostGroup("Found in this scan", hasHeading: false));
    private readonly FilteredSortedView<HostResult> missingView = new(ByIp, new HostGroup("Not seen in this scan", hasHeading: true));

    /// <summary>How the last scan of this session ended; null before any.</summary>
    private ScanOutcome? lastScan;

    /// <summary>Above this many hosts the UI asks for confirmation.</summary>
    public const long LargeScanConfirmThreshold = NetworkValidation.LargeScanHosts;

    /// <summary>Above this the engine would spawn an unreasonable number of probes.</summary>
    public const long MaxScanHostsAllowed = 65534; // /16 usable

    public DiscoveryViewModel() : this(new NetScannerService())
    {
    }

    public DiscoveryViewModel(INetScannerService scanner) : base(scanner, defaultSortColumn: "ip")
    {
        StatusText = "Enter a subnet to start.";
        HostGroups = [(HostGroup)hostView.View, (HostGroup)missingView.View];
        foreach (HostGroup group in HostGroups)
        {
            group.CollectionChanged += (_, _) => NotifyEmptyStateChanged();
        }

        PortScan.IsResultListed = () => AllHosts.Any(h => PortScan.IsFor(h) && h.HasScannedPorts);
        PortScan.CanReach = async host =>
        {
            await ReadNetworksAsync();
            bool isHere = host.IsOn(networks);
            if (!isHere)
            {
                ShowNotice($"This PC is not on the network of {host.DisplayName} now.", InfoBarSeverity.Warning);
            }

            return isHere;
        };
        PortScan.Changed += () =>
        {
            foreach (HostResult host in AllHosts)
            {
                host.IsScanningPorts = PortScan.IsScanningFor(host);
            }
        };
        PortScanViewModel.FoundHosts = () => Hosts.Where(h => h.IsOn(networks));

        ScanHistoryService.Shared.HistoryUpdated += ip =>
        {
            List<HostResult> hosts = AllHosts.Where(h => h.IpAddress == ip).ToList();
            if (hosts.Count > 0)
            {
                networks = NetworkSnapshot.Latest; // Read at the end of that scan.
                hosts.ForEach(ShowSavedPorts);
                if (SortColumn == "ports")
                {
                    Refresh();
                }
            }
        };

        ScanHistoryService.Shared.HistoryCleared += () =>
        {
            mayRecord = false; // What a running scan has found goes as well.
            UpdateSuggestions(string.Empty);
            foreach (HostResult host in AllHosts)
            {
                host.OpenPorts = null;
                host.FirstSeen = null;
            }

            if (IsShowingSaved && IsScanning)
            {
                KeepOnlyFound();
            }
            else if (IsShowingSaved)
            {
                HideSavedScan();
                StatusText = IdleStatus();
            }

            ShowMissing([]);
            StopLostPortScan();
            listedScan = listedScan?.WithoutHistory();
            UpdateSummary();
        };
    }

    /// <summary>
    /// Ends the port scan of a device that is no longer listed: nothing would
    /// show it, or could cancel it. And of one on a network that this computer
    /// has left: the ports can be of another device there.
    /// </summary>
    private void StopLostPortScan()
    {
        if (!PortScan.IsReachedOn(networks) ||
            (!IsScanning && PortScan.IsScanning && !AllHosts.Any(PortScan.IsFor)))
        {
            PortScan.Forget();
        }
    }

    /// <summary>The port scan of a device in the list.</summary>
    public DevicePortScanViewModel PortScan { get; } = new();

    // Results ----------------------------------------------------------------

    /// <summary>Every host found by the last scan, in arrival order.</summary>
    public IReadOnlyList<HostResult> Hosts => hostView.Source;

    /// <summary>Hosts matching the filter, in the chosen order. Bind the list to this.</summary>
    public ObservableCollection<HostResult> VisibleHosts => hostView.View;

    /// <summary>
    /// What to list: <see cref="VisibleHosts"/>, and below them the devices
    /// known from earlier scans that the last one did not see. Those are not
    /// counted as hosts, and only tables and exports include them, with their
    /// status.
    /// </summary>
    public ObservableCollection<HostGroup> HostGroups { get; }

    /// <summary>Every row that is listed, in order.</summary>
    public IEnumerable<HostResult> ListedHosts => HostGroups.SelectMany(group => group);

    private IEnumerable<HostResult> AllHosts => Hosts.Concat(missingView.Source);

    public int HostCount => Hosts.Count;

    public string HostCountTitle => HostCount == 1 ? "1 device" : $"{HostCount:N0} devices";

    /// <summary>For the details pane, while no device is selected.</summary>
    [ObservableProperty]
    private NetworkSummary? summary;

    /// <summary>The scan that the list is from; null while there is no list.</summary>
    private ListedScan? listedScan;

    private void UpdateSummary() => Summary = NetworkSummary.Of(Subnet, listedScan, Hosts, networks, DateTime.Now);

    private void AddHost(HostResult host)
    {
        if (!hostsByIp.TryAdd(host.IpAddress, host))
        {
            return;
        }

        host.IsThisPc = networks.IsThisPc(host.IpAddress);
        ShowSavedPorts(host);
        hostView.Add(host);
        OnPropertyChanged(nameof(HostCount));
        OnPropertyChanged(nameof(HostCountTitle));
    }

    /// <summary>The addresses that the running scan has found, or the last one did.</summary>
    private readonly HashSet<string> foundIps = new();

    private string FoundCountText => foundIps.Count == 1 ? "1 device" : $"{foundIps.Count:N0} devices";

    /// <summary>Adds a host that the running scan found, or brings its saved row up to date.</summary>
    private void OnHostFound(HostResult found)
    {
        if (!foundIps.Add(found.IpAddress))
        {
            return;
        }

        if (hostsByIp.TryGetValue(found.IpAddress, out HostResult? saved))
        {
            saved.FoundAgain(found);
            saved.IsThisPc = networks.IsThisPc(saved.IpAddress);
            hostView.Update(saved);
        }
        else
        {
            // One that was not seen before can be another device that had the
            // address. It stays where it is until this one is identified.
            AddHost(found);
        }
    }

    /// <summary>
    /// Turns the saved list into that of the new scan, row by row, so that
    /// the selection and the scroll position stay.
    /// </summary>
    private void KeepOnlyFound()
    {
        foreach (HostResult host in Hosts.ToList())
        {
            host.FirstSeen = null; // For the new scan to say.
            if (!foundIps.Contains(host.IpAddress))
            {
                hostsByIp.Remove(host.IpAddress);
                hostView.Remove(host);
            }
            else if (host.IsSaved)
            {
                // Not identified this time, so it can be another device.
                host.ApplyDetail(new HostDetail(host.IpAddress, null, null, null, null));
                ShowSavedPorts(host);
                hostView.Update(host);
            }
        }

        // From here on the list is that of the new scan, which may still run.
        listedScan = new ListedScan(listedScan!.Subnet, listedScan.Place);
        EndSavedScan();
        OnPropertyChanged(nameof(HostCount));
        OnPropertyChanged(nameof(HostCountTitle));
    }

    /// <summary>Lists the devices that were not seen. Rows that are there already stay.</summary>
    private void ShowMissing(IReadOnlyList<HostResult> devices)
    {
        foreach (HostResult row in missingView.Source.Where(row => !devices.Any(d => IsSameDevice(d, row))).ToList())
        {
            missingView.Remove(row);
        }

        foreach (HostResult device in devices.Where(d => !missingView.Source.Any(row => IsSameDevice(d, row))).ToList())
        {
            ShowSavedPorts(device);
            missingView.Add(device);
        }
    }

    private static bool IsSameDevice(HostResult a, HostResult b) => a.IpAddress == b.IpAddress && a.MacAddress == b.MacAddress;

    private void Refresh()
    {
        hostView.Refresh();
        missingView.Refresh();
    }

    private void ClearHosts()
    {
        hostsByIp.Clear();
        listedScan = null;
        hostView.Clear();
        missingView.Clear();
        OnPropertyChanged(nameof(HostCount));
        OnPropertyChanged(nameof(HostCountTitle));
    }

    [ObservableProperty]
    private string filterText = string.Empty;

    partial void OnFilterTextChanged(string value)
    {
        string f = value.Trim();
        Func<HostResult, bool> filter = f.Length == 0 ? _ => true : h => h.Matches(f);
        hostView.SetFilter(filter);
        missingView.SetFilter(filter);
    }

    private static readonly IComparer<HostResult> ByIp =
        Comparer<HostResult>.Create((a, b) => IpToSortKey(a.IpAddress).CompareTo(IpToSortKey(b.IpAddress)));

    protected override string ColumnName(string column) => column switch
    {
        "ip" => "IP address",
        "vendor" => "manufacturer",
        "mac" => "MAC address",
        "source" => "how the device was found",
        "ports" => "number of open ports",
        "found" => "time found",
        _ => column,
    };

    protected override void ApplySort()
    {
        IComparer<HostResult> comparer = HostComparer(SortColumn, SortDescending);
        hostView.SetComparer(comparer);
        missingView.SetComparer(comparer);
    }

    /// <summary>
    /// Comparer for a Discovery table column. Blank cells sort last and
    /// ties go by IP, so unnamed hosts stay in address order at the end.
    /// Ports sort by how many are open; hosts never port scanned go last.
    /// </summary>
    internal static IComparer<HostResult> HostComparer(string column, bool descending) => column switch
    {
        "name" => TableSort.ByText<HostResult>(h => h.Hostname, descending, ByIp),
        "vendor" => TableSort.ByText<HostResult>(h => h.Vendor, descending, ByIp),
        "mac" => TableSort.ByText<HostResult>(h => h.MacAddress, descending, ByIp),
        "source" => TableSort.ByText<HostResult>(h => h.Source, descending, ByIp),
        "ports" => TableSort.ByValue<HostResult, int>(h => h.HasScannedPorts ? h.OpenPortCount : null, descending, ByIp),
        "found" => TableSort.ByValue<HostResult, DateTime>(h => h.FoundAt, descending, ByIp),
        _ => TableSort.ByValue<HostResult, uint>(h => IpToSortKey(h.IpAddress), descending),
    };

    internal static uint IpToSortKey(string ip)
    {
        string[] parts = ip.Split('.');
        if (parts.Length != 4)
        {
            return 0;
        }

        uint key = 0;
        foreach (string part in parts)
        {
            if (!byte.TryParse(part, out byte b))
            {
                return 0;
            }

            key = (key << 8) | b;
        }

        return key;
    }

    // Form -----------------------------------------------------------------

    [ObservableProperty]
    private string subnet = string.Empty;

    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(MethodIndex), nameof(OptionsText), nameof(OptionsLabel))]
    private bool usePingFallback;

    /// <summary>Method box index: 0 = TCP + multicast + ARP, 1 = ICMP ping.</summary>
    public int MethodIndex
    {
        get => UsePingFallback ? 1 : 0;
        set => UsePingFallback = value < 0 ? UsePingFallback : value == 1; // -1 while the choices load
    }

    /// <summary>On the Options button: what is not as usual makes a scan find or show less.</summary>
    public string OptionsText => (UsePingFallback, IdentifyDevices) switch
    {
        (true, true) => "ICMP ping",
        (true, false) => "ICMP ping, no names",
        (false, false) => "No names",
        _ => "Options",
    };

    public string OptionsLabel => OptionsText == "Options" ? "Scan options" : $"Scan options, {OptionsText}";

    public static string DefaultMethodHint { get; } =
        "TCP probes plus mDNS, SSDP and the ARP table, so quiet phones, printers and TVs show up too.";

    public static string PingHint { get; } =
        "One ICMP ping per address. For networks that filter TCP probes; misses devices that drop ping.";

    partial void OnUsePingFallbackChanged(bool value) => AppSettings.SetBool(AppSettings.DiscoveryUsePing, value);

    /// <summary>Resolve hostnames, MACs and manufacturers (<c>--resolve</c>).</summary>
    [ObservableProperty]
    [NotifyPropertyChangedFor(nameof(OptionsText), nameof(OptionsLabel))]
    private bool identifyDevices;

    public static string IdentifyHint { get; } =
        "Looks up hostnames (mDNS, NetBIOS, DNS), MAC addresses and manufacturers. Adds a moment after the sweep.";

    partial void OnIdentifyDevicesChanged(bool value) => AppSettings.SetBool(AppSettings.DiscoveryResolve, value);

    /// <summary>First-run guidance banner. Dismissed permanently via <see cref="DismissFirstRunTip"/>.</summary>
    [ObservableProperty]
    private bool isFirstRunTipOpen;

    public void DismissFirstRunTip()
    {
        IsFirstRunTipOpen = false;
        AppSettings.SetBool(AppSettings.SeenTeachingTip, true);
    }

    /// <summary>Subnet box suggestions: this machine's networks, then recent scans.</summary>
    public ObservableCollection<SubnetSuggestion> SubnetSuggestions { get; } = new();

    public string HostEstimateText
    {
        get
        {
            if (!NetworkValidation.TryParseCidr(Subnet, out _))
            {
                return "CIDR notation, for example 192.168.1.0/24.";
            }

            long n = NetworkValidation.CountUsableHosts(Subnet.Trim());
            return $"{n:N0} {(n == 1 ? "address" : "addresses")} will be probed.";
        }
    }

    // Empty state ------------------------------------------------------------

    /// <summary>Shown when idle and the list is empty: nothing yet, nothing found, or nothing matching.</summary>
    public bool ShowEmptyState => !IsScanning && !ListedHosts.Any();

    /// <summary>
    /// The column headings: from the start of a scan, so that the first row
    /// does not jump, and also when a filter hides every row.
    /// </summary>
    public bool ShowHeadings => !ShowEmptyState || IsFilteredOut;

    private bool IsFilteredOut => AllHosts.Any();

    public string EmptyStateGlyph => IsFilteredOut ? "" : lastScan is null ? "" : "";

    public string EmptyStateTitle => IsFilteredOut ? "No matching devices" : lastScan switch
    {
        null => "Ready to discover devices",
        ScanOutcome.Cancelled => "Scan stopped",
        ScanOutcome.Failed => "Scan failed",
        _ => "No devices found",
    };

    public string EmptyStateMessage => IsFilteredOut
        ? $"None of the {CountText(HostCount, missingView.Source.Count)} match “{FilterText.Trim()}”."
        : lastScan switch
        {
            null => "Find every device on your network: computers, phones, printers, TVs and smart home gear. Check the subnet and press Scan. A /24 usually takes a second or two.",
            ScanOutcome.Cancelled => "It stopped before any device was found. Press Scan to run it again.",
            ScanOutcome.Failed => "It could not finish. Press Scan to try again.",
            _ => "Nothing answered on this subnet. Check the subnet, or try the ICMP ping method.",
        };

    private void NotifyEmptyStateChanged()
    {
        OnPropertyChanged(nameof(ShowEmptyState));
        OnPropertyChanged(nameof(ShowHeadings));
        OnPropertyChanged(nameof(EmptyStateGlyph));
        OnPropertyChanged(nameof(EmptyStateTitle));
        OnPropertyChanged(nameof(EmptyStateMessage));
    }

    protected override void OnScanStateChanged()
    {
        ScanCommand.NotifyCanExecuteChanged();
        OnPropertyChanged(nameof(CanScanOrStop));
        NotifyEmptyStateChanged();
    }

    // Validation -------------------------------------------------------------

    public string SubnetErrorText
    {
        get
        {
            if (string.IsNullOrWhiteSpace(Subnet))
            {
                return string.Empty;
            }

            if (!NetworkValidation.TryParseCidr(Subnet, out string error))
            {
                return error;
            }

            long n = NetworkValidation.CountUsableHosts(Subnet.Trim());
            return n > MaxScanHostsAllowed ? $"Too large ({n:N0} addresses). Use /16 or smaller." : string.Empty;
        }
    }

    public bool HasSubnetError => !string.IsNullOrEmpty(SubnetErrorText);

    public bool CanScan => !IsScanning
        && !string.IsNullOrWhiteSpace(Subnet)
        && !HasSubnetError
        && !IsEngineMissing;

    public bool CanScanOrStop => IsScanning || CanScan;

    partial void OnSubnetChanged(string value)
    {
        ScanCommand.NotifyCanExecuteChanged();
        OnPropertyChanged(nameof(CanScanOrStop));
        OnPropertyChanged(nameof(HostEstimateText));
        OnPropertyChanged(nameof(SubnetErrorText));
        OnPropertyChanged(nameof(HasSubnetError));
        if (!IsScanning && lastScan is null && !IsShowingSaved)
        {
            StatusText = IdleStatus();
        }

        UpdateSummary();
    }

    private string IdleStatus()
    {
        if (string.IsNullOrWhiteSpace(Subnet))
        {
            return "Enter a subnet to start.";
        }

        if (HasSubnetError || !NetworkValidation.TryParseCidr(Subnet, out _))
        {
            return "Enter a valid subnet to start.";
        }

        long n = NetworkValidation.CountUsableHosts(Subnet.Trim());
        return $"Ready to probe {n:N0} {(n == 1 ? "address" : "addresses")}. Press Scan or F5.";
    }

    // Suggestions ------------------------------------------------------------

    /// <summary>
    /// Fills the subnet box dropdown. An empty filter lists everything, so
    /// focusing the box shows all known networks at once.
    /// </summary>
    public void UpdateSuggestions(string filter)
    {
        suggestionFilter = filter;
        string f = filter.Trim();
        var items = localSubnets
            .Select(s => new SubnetSuggestion(s.Cidr, s.AdapterName))
            .Concat(AppSettings.GetRecent(AppSettings.DiscoveryRecent)
                .Select(r => new SubnetSuggestion(r, "Recent")))
            .GroupBy(s => s.Cidr)
            .Select(g => g.First())
            .Where(s => f.Length == 0 || s.Cidr.Contains(f, StringComparison.OrdinalIgnoreCase) ||
                        s.Label.Contains(f, StringComparison.OrdinalIgnoreCase));

        SubnetSuggestions.Clear();
        foreach (SubnetSuggestion item in items)
        {
            SubnetSuggestions.Add(item);
        }
    }

    private string suggestionFilter = string.Empty;

    // Networks ---------------------------------------------------------------

    /// <summary>
    /// The subnet the app itself put in the box. While the box still holds
    /// it, it follows the computer to another network; once the user changes
    /// it or scans it, it is theirs and stays.
    /// </summary>
    private string? offeredSubnet;

    private void OfferSubnet()
    {
        offeredSubnet = LocalNetwork.SubnetToOffer(
            AppSettings.GetString(AppSettings.DiscoverySubnet),
            AppSettings.GetBool(AppSettings.DiscoverySubnetAttached),
            localSubnets, Subnet);
        Subnet = offeredSubnet;
    }

    /// <summary>
    /// Keeps the networks current while the app is open. Connecting raises a
    /// burst of events, the first before the default route is there, so the
    /// list is read once they have been quiet for a second.
    /// </summary>
    private void FollowNetworkChanges()
    {
        DispatcherQueue queue = DispatcherQueue.GetForCurrentThread();
        DispatcherQueueTimer settled = queue.CreateTimer();
        settled.Interval = TimeSpan.FromSeconds(1);
        settled.IsRepeating = false;
        settled.Tick += async (_, _) => await RefreshLocalSubnetsAsync();

        // Raised on another thread. Start() on a running timer starts it over.
        // The lambda is needed: WinRT cannot take a method of its own object as
        // the callback, and throws.
        NetworkChange.NetworkAddressChanged += (_, _) => queue.TryEnqueue(() => settled.Start());
    }

    private async Task RefreshLocalSubnetsAsync()
    {
        await RefreshHistoryForHostsAsync(); // Results of the network left behind.

        List<LocalSubnet> current = networks.LocalSubnets();
        if (!current.SequenceEqual(localSubnets))
        {
            localSubnets = current;
            UpdateSuggestions(suggestionFilter);
            if (Subnet == offeredSubnet)
            {
                OfferSubnet();
            }
        }

        // Also when the subnet is the same: that can be another network.
        ShowSavedScan();
        StopLostPortScan();
        UpdateSummary();
    }

    // Results of an earlier launch -------------------------------------------

    private SavedScan? shownScan;
    private DispatcherQueueTimer? ageTimer;

    /// <summary>The list is from an earlier launch, and says so.</summary>
    [ObservableProperty]
    private bool isShowingSaved;

    /// <summary>
    /// Fills the list with what the last scan of this network found, until
    /// there is a scan. On another network it goes away again.
    /// </summary>
    private void ShowSavedScan()
    {
        if (IsScanning || (lastScan is not null && scanAtLaunch is null))
        {
            return;
        }

        // A subnet that the user is typing is not asking for its results.
        string? subnet = Subnet == offeredSubnet ? Subnet : shownScan?.Subnet ?? scanAtLaunch?.Subnet;
        string? network = NetworkOf(subnet);

        // The user has not asked for the scan at launch, so its results also
        // go when the computer leaves the network.
        if (lastScan is not null)
        {
            // Not when that only cannot be told: Windows forgets the router's MAC address at times.
            if ((network is null ? LocalNetwork.IsAttached(scanAtLaunch!.Subnet, localSubnets) : network == scanAtLaunch?.Network) &&
                NetworkValidation.NormalizeCidr(subnet) == scanAtLaunch?.Subnet)
            {
                return;
            }

            lastScan = null;
            scanAtLaunch = null;
            ClearHosts();
            StatusText = IdleStatus();
        }

        SavedScan? saved = subnet is null ? null : SavedScans.Shared.Get(network, subnet);
        if (IsShowingSaved && saved?.Network == shownScan?.Network && saved?.Subnet == shownScan?.Subnet)
        {
            return;
        }

        if (IsShowingSaved)
        {
            HideSavedScan();
            StatusText = IdleStatus();
        }

        if (saved is null)
        {
            return;
        }

        savedNote = "Press Scan to look again.";
        ListSavedScan(saved);
        StatusText = SavedStatus();
        StartAging();
    }

    private void ListSavedScan(SavedScan saved)
    {
        ClearHosts();
        shownScan = saved;
        IsShowingSaved = true;
        listedScan = ListedScan.From(saved, networks.PlaceOf(NetworkValidation.FirstHost(saved.Subnet)!));
        List<HostResult> hosts = saved.ToHosts().ToList();
        hosts.Where(h => !h.IsMissing).ToList().ForEach(AddHost);
        ShowMissing(hosts.Where(h => h.IsMissing).ToList());
    }

    /// <summary>Keeps "5 minutes ago" true, in the status and in the summary.</summary>
    private void StartAging()
    {
        if (ageTimer is null)
        {
            ageTimer = DispatcherQueue.GetForCurrentThread().CreateTimer();
            ageTimer.Interval = TimeSpan.FromMinutes(1);
            ageTimer.Tick += (_, _) =>
            {
                RefreshAge();
                UpdateSummary();
            };
        }

        ageTimer.Start();
    }

    /// <summary>The network that a scan of the subnet would be on; null when it cannot be recognised.</summary>
    private string? NetworkOf(string? subnet) =>
        NetworkValidation.FirstHost(subnet) is { } first ? networks.PlaceOf(first).Network : null;

    private void EndSavedScan()
    {
        ageTimer?.Stop();
        shownScan = null;
        IsShowingSaved = false;
    }

    private void HideSavedScan()
    {
        EndSavedScan();
        ClearHosts();
    }

    /// <summary>
    /// Scans the network again when the app opens on it, if its last devices
    /// are on screen. Scanning any other unasked, such as that of a café, is
    /// not ours to decide.
    /// </summary>
    private async Task RescanAtLaunchAsync()
    {
        if (!IsShowingSaved || !AppSettings.GetBool(AppSettings.DiscoveryRescanAtLaunch, true))
        {
            return;
        }

        // The computer can have moved since the list was shown.
        await ReadNetworksAsync();
        if (IsShowingSaved && CanScan && Subnet == offeredSubnet &&
            LocalNetwork.MayRescan(Subnet, localSubnets) && NetworkOf(Subnet) == shownScan?.Network)
        {
            scanAtLaunch = shownScan;
            await ScanAsync(Subnet.Trim());
        }
    }

    /// <summary>What the scan at launch brought up to date, until the user scans.</summary>
    private SavedScan? scanAtLaunch;

    private string savedStatus = string.Empty;
    private string savedNote = string.Empty;

    private string SavedStatus() => savedStatus =
        $"{shownScan!.Subnet} as scanned {Age.Text(DateTime.Now - shownScan.ScannedAt)}. {savedNote}";

    private void RefreshAge()
    {
        // Something else may be there by now, such as "Copied".
        if (IsShowingSaved && StatusText == savedStatus)
        {
            SetStatusQuietly(SavedStatus());
        }
    }

    // Startup ---------------------------------------------------------------

    private bool loaded;

    /// <summary>
    /// One-time startup: restore the form and probe the engine. The page is
    /// cached, so navigating back must not repeat this (it would overwrite
    /// what the user typed and re-open dismissed bars).
    /// </summary>
    public async Task LoadAsync()
    {
        if (loaded)
        {
            return;
        }

        loaded = true;
        IsFirstRunTipOpen = !AppSettings.GetBool(AppSettings.SeenTeachingTip);
        networks = NetworkSnapshot.Read(); // The window only opens after this, with the saved devices in it.
        localSubnets = networks.LocalSubnets();
        FollowNetworkChanges();
        UpdateSuggestions(string.Empty);

        // Restore last session.
        UsePingFallback = AppSettings.GetBool(AppSettings.DiscoveryUsePing);
        IdentifyDevices = AppSettings.GetBool(AppSettings.DiscoveryResolve, true);
        OfferSubnet();
        StatusText = IdleStatus();
        SavedScans.Shared.ForgetOld();
        ShowSavedScan();
        UpdateSummary();

        await ProbeEngineAsync();
        await RescanAtLaunchAsync();
    }

    /// <summary>The networks as last looked at, to match saved port results to hosts.</summary>
    private NetworkSnapshot networks = NetworkSnapshot.Empty;

    private int startedReads, latestRead;

    /// <summary>
    /// Looks at the networks again, without the window waiting for it. Other
    /// things can happen meanwhile, so check after it what has to be true.
    /// </summary>
    private async Task ReadNetworksAsync()
    {
        int read = ++startedReads;
        NetworkSnapshot now = await NetworkSnapshot.ReadAsync();
        if (read > latestRead) // Or one that started later was faster.
        {
            latestRead = read;
            networks = now;
        }
    }

    /// <summary>
    /// Updates all discovered hosts with any port scan history recorded for them.
    /// </summary>
    public async Task RefreshHistoryForHostsAsync()
    {
        await ReadNetworksAsync();
        ShowSavedPortsOfAll();
    }

    private void ShowSavedPortsOfAll()
    {
        foreach (HostResult host in AllHosts)
        {
            ShowSavedPorts(host);
        }
    }

    private void ShowSavedPorts(HostResult host)
    {
        HostPlace place = networks.PlaceOf(host.IpAddress);
        HostPlace foundIn = host.FoundIn ?? place;
        if (!foundIn.IsSameNetworkAs(place))
        {
            host.OpenPorts = null;
            host.IsScanningPorts = PortScan.IsScanningFor(host);
            return;
        }

        // The router's MAC address may only be known after the sweep.
        host.FoundIn = foundIn.Network is null ? place : foundIn;
        host.IsScanningPorts = PortScan.IsScanningFor(host); // On a row that is new since.
        place = place with { Mac = host.CurrentMacAddress ?? place.Mac };
        bool isSaved = ScanHistoryService.Shared.TryGet(host.IpAddress, place, out var saved) &&
            !ScanHistoryService.AreDifferent(saved.MacAddress, host.MacAddress);
        host.ScannedRange = isSaved ? saved!.PortRange : null;
        host.OpenPorts = isSaved ? saved!.OpenPorts : null;
    }

    // Commands ----------------------------------------------------------------

    [RelayCommand(CanExecute = nameof(CanScan))]
    private async Task ScanAsync()
    {
        if (!NetworkValidation.TryParseCidr(Subnet, out string error))
        {
            ShowNotice(error, InfoBarSeverity.Warning);
            return;
        }

        string target = Subnet.Trim();
        long hostCount = NetworkValidation.CountUsableHosts(target);
        if (hostCount > LargeScanConfirmThreshold && ConfirmLargeScanAsync is not null &&
            !await ConfirmLargeScanAsync($"This will probe {hostCount:N0} addresses and may take a while. Continue?"))
        {
            StatusText = "Large scan not started.";
            return;
        }

        await ReadNetworksAsync();
        if (!CanScan)
        {
            return; // The scan at launch was first.
        }

        offeredSubnet = null;
        scanAtLaunch = null;
        AppSettings.SetString(AppSettings.DiscoverySubnet, target);
        AppSettings.SetBool(AppSettings.DiscoverySubnetAttached, LocalNetwork.IsAttached(target, localSubnets));
        AppSettings.PushRecent(AppSettings.DiscoveryRecent, target);
        UpdateSuggestions(string.Empty);
        await ScanAsync(target);
    }

    /// <summary>False once the history was cleared during the scan.</summary>
    private bool mayRecord;

    private async Task ScanAsync(string target)
    {
        lastScan = null;
        mayRecord = true;
        foundIps.Clear();
        var options = new SubnetScanOptions(UsePingFallback, IdentifyDevices);
        string? network = NetworkOf(target);
        using var route = new RouteWatch(NetworkValidation.FirstHost(target)!);

        // What was found while the computer changed networks can be from either.
        bool HasMoved() => route.HasChanged || (network is not null && network != NetworkOf(target));

        // A saved list of the same range stays until the new one is complete.
        bool updatesSaved = IsShowingSaved && network == shownScan?.Network &&
            NetworkValidation.NormalizeCidr(target) == shownScan?.Subnet;

        // Created here on the UI thread: callbacks arrive on the UI thread.
        var hostProgress = Callbacks.Create<HostResult>(host =>
        {
            OnHostFound(host);
            UpdateSummary();
            RefreshProgress();
        });
        var detailProgress = Callbacks.Create<HostDetail>(detail =>
        {
            if (hostsByIp.TryGetValue(detail.IpAddress, out HostResult? host))
            {
                host.ApplyDetail(detail);
                if (host.HasMacAddress && missingView.Source.FirstOrDefault(h => IsSameDevice(h, host)) is { } back)
                {
                    missingView.Remove(back);
                }

                ShowSavedPorts(host); // The MAC address may be another device's.
                hostView.Update(host);
            }
        });

        bool isComplete = false;
        bool isCompared = false;
        lastScan = await RunScanAsync(
            () =>
            {
                if (!updatesSaved)
                {
                    HideSavedScan();
                    listedScan = new ListedScan(target, networks.PlaceOf(NetworkValidation.FirstHost(target)!));
                }

                listedScan = listedScan?.Updating();
                UpdateSummary();
            },
            elapsed => ScanningStatus(target, elapsed),
            async (token, stopwatch) =>
            {
                SubnetScanResult result = await Scanner.ScanSubnetAsync(
                    target, options, hostProgress, detailProgress, Callbacks.Create<string>(AppendLogLine), token,
                    Callbacks.Create<ScanProgress>(ReportScanProgress));

                string total = FormatElapsed(stopwatch.Elapsed); // Without the time to save it.
                isComplete = result.Summary is not null; // Not if the engine stopped halfway.
                await ReadNetworksAsync();
                if (IsShowingSaved && (!isComplete || HasMoved()))
                {
                    savedNote = isComplete
                        ? "The computer changed networks during the new scan."
                        : "The new scan did not finish.";
                    StatusText = SavedStatus();
                    return;
                }

                if (IsShowingSaved)
                {
                    KeepOnlyFound();
                }

                // The sweep may have been the first to reach the router.
                ShowSavedPortsOfAll();

                RecordedScan recorded = isComplete && mayRecord && !HasMoved()
                    ? SavedScans.Shared.Record(NetworkOf(target), target, Hosts, options.UsePing, options.Resolve)
                    : RecordedScan.Nothing;
                isCompared = recorded.IsCompared;
                ShowMissing(recorded.Missing);

                int newCount = Hosts.Count(h => h.IsNew);
                StatusText = result.Hosts.Count == 0
                    ? $"No devices found on {target} ({total})."
                    : $"{HostCountTitle} found on {target} in {total}{(newCount > 0 ? $", {newCount:N0} new" : "")}.";
            },
            elapsed =>
            {
                if (IsShowingSaved)
                {
                    savedNote = "The new scan was stopped.";
                    return SavedStatus();
                }

                return CurrentProgress is { } at
                    ? $"Stopped after {FormatElapsed(elapsed)}, {PhaseName(at.Phase)} at {at.Text} — {FoundCountText} found."
                    : $"Stopped after {FormatElapsed(elapsed)} — {FoundCountText} found.";
            },
            ending: ReadNetworksAsync);

        if (IsShowingSaved)
        {
            if (lastScan == ScanOutcome.Failed)
            {
                savedNote = "The new scan failed.";
                SetStatusQuietly(SavedStatus()); // "Scan failed." was just said.
            }

            bool hasMoved = HasMoved();
            lastScan = null;
            ShowSavedScan(); // Takes the list away on another network.
            if (IsShowingSaved && hasMoved)
            {
                // The computer is back. What was found can be from the other network.
                ListSavedScan(shownScan!);
            }
            else if (IsShowingSaved)
            {
                // Those that were found after all would be listed twice.
                ShowMissing(shownScan!.StillMissing(missingView.Source, Hosts.Where(h => foundIps.Contains(h.IpAddress)).ToList()));
            }
        }
        else if (listedScan is not null)
        {
            listedScan = listedScan.Ended(
                DateTime.Now, HasMoved() ? null : networks.PlaceOf(NetworkValidation.FirstHost(target)!),
                isComplete, isCompared, options.Resolve);
            StartAging();
        }

        if (!isComplete)
        {
            ShowSavedPortsOfAll();
        }

        // Names arrive after the sweep; filter and "Sort by name" need them.
        Refresh();
        NotifyEmptyStateChanged();
        StopLostPortScan();
        UpdateSummary();
    }

    /// <summary>
    /// Status while scanning. Each phase names itself, since the bar
    /// restarts for each: "Scanning 192.168.1.0/24 • 42% • 1.2s • 7 devices found…".
    /// </summary>
    private string ScanningStatus(string target, TimeSpan elapsed)
    {
        string time = FormatElapsed(elapsed);
        return CurrentProgress?.Phase switch
        {
            ScanProgress.ArpPhase => $"Checking quiet devices • {ProgressStatusPart(false)} • {time} • {FoundCountText} found…",
            ScanProgress.IdentifyPhase => $"Identifying devices • {ProgressStatusPart(false)} • {time} • {FoundCountText} found…",
            null => $"Scanning {target} • {time} • {FoundCountText} found…",
            _ => $"Scanning {target} • {ProgressStatusPart(false)} • {time} • {FoundCountText} found…",
        };
    }

    private static string PhaseName(string phase) => phase switch
    {
        ScanProgress.ArpPhase => "checking quiet devices",
        ScanProgress.IdentifyPhase => "identifying devices",
        _ => "sweep",
    };

    // Copy button: the main part copies IP addresses; its dropdown offers
    // the other columns and the whole table. All act on the visible rows.

    [RelayCommand]
    private void CopyResults() => CopyColumn(h => h.IpAddress, "IP addresses");

    [RelayCommand]
    private void CopyNames() => CopyColumn(h => h.Hostname, "names");

    [RelayCommand]
    private void CopyMacAddresses() => CopyColumn(h => h.MacAddress, "MAC addresses");

    [RelayCommand]
    private void CopyTable()
    {
        if (ListedHosts.Any())
        {
            CopyToClipboard(HostResult.FormatTable(ListedHosts), $"Copied a table of {ListedCountText} to the clipboard.");
        }
    }

    // The selected rows, or those of the row menu.

    /// <summary>As the table, so that they paste into the cells of a spreadsheet.</summary>
    public void CopyRows(IReadOnlyList<HostResult> hosts) =>
        CopyToClipboard(HostResult.FormatTable(hosts), $"Copied {NamesOf(hosts)} to the clipboard.");

    /// <summary>One value per line, of the devices where it is known.</summary>
    public void CopyField(IReadOnlyList<HostResult> hosts, string what, Func<HostResult, string?> field)
    {
        List<string> values = hosts.Select(field).OfType<string>().Where(value => value.Length > 0).ToList();
        if (values is [var value] && hosts.Count == 1)
        {
            CopyToClipboard(value, value == hosts[0].IpAddress
                ? $"Copied {value} to the clipboard."
                : $"Copied {what} for {hosts[0].IpAddress}: {value}");
        }
        else if (values.Count > 0)
        {
            CopyToClipboard(TextTable.Column(values),
                $"Copied {what} for {(values.Count == hosts.Count ? "" : $"{values.Count:N0} of ")}{hosts.Count:N0} devices.");
        }
    }

    public void CopyAllDetails(IReadOnlyList<HostResult> hosts) =>
        CopyToClipboard(
            string.Join(Environment.NewLine + Environment.NewLine, hosts.Select(h => h.AllDetailsText)),
            $"Copied all details for {NamesOf(hosts)}.");

    private static string NamesOf(IReadOnlyList<HostResult> hosts) =>
        hosts.Count == 1 ? hosts[0].IpAddress : $"{hosts.Count:N0} devices";

    private string ListedCountText => CountText(VisibleHosts.Count, missingView.View.Count);

    /// <summary>"12 devices", or "12 devices and 3 not seen".</summary>
    private static string CountText(int hosts, int missing) =>
        $"{hosts:N0} {(hosts == 1 ? "device" : "devices")}{(missing > 0 ? $" and {missing:N0} not seen" : "")}";

    /// <summary>One value per line, skipping hosts where that field is unknown.</summary>
    private void CopyColumn(Func<HostResult, string?> field, string what)
    {
        if (VisibleHosts.Count == 0)
        {
            return;
        }

        List<string> values = VisibleHosts.Select(field).OfType<string>().Where(v => v.Length > 0).ToList();
        int missing = VisibleHosts.Count - values.Count;
        if (values.Count == 0)
        {
            StatusText = $"No {what} known for the listed devices.";
            return;
        }

        CopyToClipboard(TextTable.Column(values),
            $"Copied {values.Count:N0} {what} to the clipboard" +
            (missing > 0 ? $" ({missing:N0} {(missing == 1 ? "device has" : "devices have")} none)." : "."));
    }

    [RelayCommand]
    private async Task ExportCsvAsync()
    {
        if (!ListedHosts.Any())
        {
            ShowNotice("Nothing to export yet — run a scan first.", InfoBarSeverity.Warning);
            return;
        }

        await SaveCsvAsync("devices", HostResult.FormatCsv(ListedHosts), ListedCountText);
    }
}
