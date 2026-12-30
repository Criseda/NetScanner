namespace NetScannerDesktop.Models;

/// <summary>
/// How a scan ended. Only a <see cref="Finished"/> one may say that nothing
/// is there: a stopped or failed scan has not looked everywhere.
/// </summary>
public enum ScanOutcome
{
    Finished,
    Cancelled,
    Failed,
}
