using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace NetScannerDesktop.Services;

/// <summary>
/// Native file saving. Prefers FileSavePicker (HWND-initialized so it
/// works packaged and unpackaged); falls back to Documents\NetScanner
/// when the picker is unavailable.
/// </summary>
public static class FileSaver
{
    public static async Task<string?> SaveTextWithPickerAsync(
        Microsoft.UI.Xaml.Window? window,
        string suggestedName,
        string extension,
        string content)
    {
        if (window is not null)
        {
            bool picking = true;
            try
            {
                var picker = new FileSavePicker();
                InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(window));
                picker.SuggestedStartLocation = PickerLocationId.DocumentsLibrary;
                picker.SuggestedFileName = $"{suggestedName}-{DateTime.Now:yyyy-MM-dd-HHmmss}";
                picker.FileTypeChoices.Add("CSV (comma-separated values)", new List<string> { extension });
                picker.DefaultFileExtension = extension;

                Windows.Storage.StorageFile? file = await picker.PickSaveFileAsync();
                picking = false;
                if (file is null)
                {
                    return null; // user cancelled
                }

                await Windows.Storage.FileIO.WriteTextAsync(file, content);
                return file.Path;
            }
            catch (Exception ex) when (IsFileError(ex.HResult))
            {
                // The picker opens the chosen file itself, so this can come
                // from either call. Saving somewhere else instead would leave
                // that file as it was, and look like success.
                throw new IOException("The file is open in another program, or cannot be written.", ex);
            }
            catch when (picking)
            {
                // No picker: fall through to the Documents fallback below.
            }
        }

        return await ResultExporter.SaveTextAsync(suggestedName, extension, content);
    }

    /// <summary>
    /// Win32 errors about the file itself: access denied, write protected,
    /// in use, locked and disk full.
    /// </summary>
    private static bool IsFileError(int hresult) => unchecked((uint)hresult) is
        0x80070005 or 0x80070013 or 0x80070020 or 0x80070021 or 0x80070027 or 0x80070070;
}
