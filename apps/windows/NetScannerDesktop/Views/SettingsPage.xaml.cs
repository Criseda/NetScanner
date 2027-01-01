using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Navigation;
using NetScannerDesktop.ViewModels;
using Windows.ApplicationModel.DataTransfer;

namespace NetScannerDesktop.Views;

/// <summary>
/// Settings page: theme, defaults, history, and About.
/// </summary>
public sealed partial class SettingsPage : Page
{
    public SettingsViewModel ViewModel { get; } = new();

    public SettingsPage()
    {
        InitializeComponent();
        ViewModel.ApplyTheme = theme => PageHelpers.Shell?.ApplyTheme(theme);
    }

    protected override async void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        await ViewModel.LoadAsync();
    }

    private void DefaultPortRange_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == Windows.System.VirtualKey.Enter && sender is TextBox box)
        {
            ViewModel.DefaultPortRange = box.Text;
        }
    }

    private void ConfirmClearHistory_Click(object sender, RoutedEventArgs e)
    {
        ViewModel.ClearHistoryCommand.Execute(null);
        ClearHistoryFlyout.Hide();
    }

    private void CopyCrashLogPath_Click(object sender, RoutedEventArgs e)
    {
        var package = new DataPackage();
        package.SetText(ViewModel.CrashLogPath);
        Clipboard.SetContent(package);
    }
}
