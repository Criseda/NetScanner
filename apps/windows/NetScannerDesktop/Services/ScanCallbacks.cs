using System;

namespace NetScannerDesktop.Services;

/// <summary>
/// Callbacks for one scan after another. A cancelled scan ends at once, while
/// what its engine had already printed is still on its way to the UI thread.
/// That must not arrive in the scan that comes next.
/// </summary>
public sealed class ScanCallbacks
{
    private int scan;

    /// <summary>
    /// As <see cref="Progress{T}"/>, for the scan that runs next or is running:
    /// silent after <see cref="End"/>. Use from the UI thread only.
    /// </summary>
    public IProgress<T> Create<T>(Action<T> handler)
    {
        int mine = scan;
        return new Progress<T>(value =>
        {
            if (mine == scan)
            {
                handler(value);
            }
        });
    }

    public void End() => scan++;
}
