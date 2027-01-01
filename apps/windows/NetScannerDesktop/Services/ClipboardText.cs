using System.Runtime.InteropServices;
using Windows.ApplicationModel.DataTransfer;

namespace NetScannerDesktop.Services;

public static class ClipboardText
{
    /// <summary>Copies a text so that it can still be pasted after the app closes.</summary>
    public static void Copy(string text)
    {
        var package = new DataPackage();
        package.SetText(text);
        Clipboard.SetContent(package);

        try
        {
            // Until then, Windows asks this app for the text on every paste.
            Clipboard.Flush();
        }
        catch (COMException)
        {
            // Another program is using the clipboard. Pasting works while the app is open.
        }
    }
}
