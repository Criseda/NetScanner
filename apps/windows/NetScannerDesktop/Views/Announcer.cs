using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;

namespace NetScannerDesktop.Views;

/// <summary>
/// Tells a screen reader what changed on screen. A live setting alone does
/// nothing: WinUI leaves it to the app to say when the text has changed.
/// </summary>
public static class Announcer
{
    /// <summary>Announces a text whenever it changes, for messages that come and go.</summary>
    public static readonly DependencyProperty IsLiveProperty = DependencyProperty.RegisterAttached(
        "IsLive", typeof(bool), typeof(Announcer), new PropertyMetadata(false, OnIsLiveChanged));

    public static bool GetIsLive(TextBlock text) => (bool)text.GetValue(IsLiveProperty);

    public static void SetIsLive(TextBlock text, bool value) => text.SetValue(IsLiveProperty, value);

    private static void OnIsLiveChanged(DependencyObject d, DependencyPropertyChangedEventArgs e)
    {
        if (d is TextBlock text && e.NewValue is true)
        {
            // Later, as a message is often still hidden when its text is set.
            text.RegisterPropertyChangedCallback(TextBlock.TextProperty, (_, _) =>
                text.DispatcherQueue.TryEnqueue(() =>
                {
                    if (text.Text.Length > 0 && text.Visibility == Visibility.Visible)
                    {
                        PeerOf(text)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
                    }
                }));
        }
    }

    /// <summary>Says <paramref name="message"/> once; a newer one replaces it if it is still waiting.</summary>
    /// <param name="source">What it is about. Nothing is said while that is not on screen.</param>
    public static void Say(TextBlock source, string message)
    {
        if (source.IsLoaded)
        {
            PeerOf(source)?.RaiseNotificationEvent(
                AutomationNotificationKind.Other, AutomationNotificationProcessing.MostRecent, message, "NetScannerStatus");
        }
    }

    private static AutomationPeer? PeerOf(TextBlock text) => FrameworkElementAutomationPeer.CreatePeerForElement(text);
}
