import Foundation
import NetScannerKit

/// What the menu bar needs to know about the results of the visible
/// screen, and does with them.
extension AppModel {
    var hasVisibleResults: Bool {
        switch section {
        case .discovery: !discovery.visibleHosts.isEmpty
        case .portScan: !portScan.visiblePorts.isEmpty
        }
    }

    /// The device that is selected on Discovery, when it is only one. Rows
    /// that the search hides do not count, as in the inspector.
    var selectedDevice: DiscoveredHost? {
        let devices = section == .discovery ? discovery.selectedHosts : []
        return devices.count == 1 ? devices[0] : nil
    }

    /// The addresses of the selected rows: of devices on Discovery, and
    /// with the port on Port Scan.
    var selectedAddresses: [String] {
        switch section {
        case .discovery:
            return discovery.selectedHosts.map(\.ip.description)
        case .portScan:
            guard let host = portScan.scannedHost else { return [] }
            return portScan.selectedPorts.map { "\(host):\($0.port)" }
        }
    }

    /// The web pages of the ports selected on Port Scan.
    var selectedPortPages: [URL] {
        guard section == .portScan, let host = portScan.scannedHost else { return [] }
        return portScan.selectedPorts.filter(\.isWeb).compactMap { $0.webURL(host: host) }
    }

    func copyAllResults() {
        switch section {
        case .discovery: discovery.copyRows(of: discovery.visibleHosts)
        case .portScan: SystemActions.copy(ResultExport.tabSeparated(portScan.visiblePorts))
        }
    }

    func exportResults() {
        switch section {
        case .discovery: discovery.exportCSV()
        case .portScan: portScan.exportCSV()
        }
    }
}
