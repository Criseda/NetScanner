using System.Collections.ObjectModel;
using System.ComponentModel;

namespace NetScannerDesktop.Models;

/// <summary>A section of the device list. The devices that were found need no heading.</summary>
public sealed partial class HostGroup : ObservableCollection<HostResult>
{
    private readonly string name;

    public HostGroup(string name, bool hasHeading)
    {
        this.name = name;
        HasHeading = hasHeading;
        CollectionChanged += (_, _) => OnPropertyChanged(new PropertyChangedEventArgs(nameof(Heading)));
    }

    public bool HasHeading { get; }

    public string Heading => $"{name} ({Count:N0})";

    /// <summary>For screen readers, which name the section after it.</summary>
    public override string ToString() => Heading;
}
