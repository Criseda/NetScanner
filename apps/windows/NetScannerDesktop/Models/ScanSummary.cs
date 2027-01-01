using System;

namespace NetScannerDesktop.Models;

/// <summary>
/// What ns reports at the end of a discovery scan.
/// </summary>
public sealed record ScanSummary(int HostCount, TimeSpan Elapsed);
