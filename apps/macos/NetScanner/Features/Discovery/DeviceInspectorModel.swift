import Foundation
import NetScannerKit

/// State of the inspector: whether it is open, and the port scan that
/// runs in it.
///
/// The scan is apart from the Port Scan screen, whose host and results it
/// leaves alone. It goes on while another device is selected.
@Observable
final class DeviceInspectorModel {
    let activity = ScanActivity()

    var isShown: Bool {
        didSet { UserDefaults.standard.set(isShown, forKey: Self.isShownKey) }
    }

    /// The running scan, or the last one until its result is saved with
    /// the device.
    private var latestScan: DevicePortScan?

    /// Where the list was when that scan started.
    private var place: HostPlace?

    /// False once the history was cleared during the scan.
    private var mayRecord = true

    /// A scan that was requested and could be slow, for the question about
    /// it.
    struct SlowScan {
        let host: IPv4
        let warning: String
    }

    var slowScan: SlowScan?

    private static let isShownKey = "discovery.showsInspector"

    init() {
        isShown = UserDefaults.standard.bool(forKey: Self.isShownKey)
    }

    /// The scan of `host` if there is more to show than the saved result:
    /// it runs, was stopped or failed.
    func unsavedScan(of host: DiscoveredHost) -> DevicePortScan? {
        guard let latestScan, latestScan.isOf(host) else { return nil }
        return latestScan
    }

    func isScanning(_ host: DiscoveredHost) -> Bool {
        guard activity.isRunning, let scan = unsavedScan(of: host) else { return false }
        return !scan.isComplete
    }

    /// Scans `host`, a device of the list that is at `place`. Takes the
    /// place of a scan of another device. `completion` gets the result once
    /// the scan finishes, not when it is stopped or fails.
    func scanPorts(
        of host: DiscoveredHost, listedAt place: HostPlace?, options: PortScanOptions,
        with engine: ScanEngine, completion: @escaping (PortScanResult) -> Void
    ) {
        guard !isScanning(host) else { return }
        latestScan = DevicePortScan(of: host)
        self.place = place
        mayRecord = true
        activity.run(.portScan(options), with: engine) { [weak self] batch in
            guard let self else { return }
            latestScan?.apply(batch)
            if mayRecord, let scan = latestScan, scan.isComplete {
                completion(PortScanResult(openPorts: scan.ports, scannedPorts: options.ports))
            }
        }
    }

    /// The list is of another network now, where the address of this scan
    /// is another device's.
    func forgetScan(unlessListIsAt listPlace: HostPlace?) {
        guard let place, let listPlace, !listPlace.isSameNetwork(as: place) else { return }
        activity.stop()
        latestScan = nil
        self.place = nil
    }

    /// Saved results are gone, and so is what is left of a scan. One that
    /// runs still shows what it finds, but saves nothing.
    func historyCleared() {
        if activity.isRunning { mayRecord = false } else { latestScan = nil }
    }

    /// Stops the scan if the list no longer has its device. `listed` gives
    /// the device at an address.
    func stopScan(unlessListed listed: (IPv4) -> DiscoveredHost?) {
        guard activity.isRunning, let scan = latestScan else { return }
        if let host = listed(scan.device.ip), scan.isOf(host) { return }
        activity.stop()
    }

    /// The device at `ip` has a new saved result, from here or from the
    /// Port Scan screen, which is what to show from now on. A scan that
    /// still runs here is newer.
    func resultSaved(for ip: IPv4) {
        guard let scan = latestScan, scan.device.ip == ip else { return }
        if scan.isComplete || !activity.isRunning { latestScan = nil }
    }
}

extension PortScanOptions {
    /// A scan of `host` as Settings has it, and as the app has it if a
    /// setting cannot be used.
    static func fromSettings(host: IPv4) -> PortScanOptions {
        let range = UserDefaults.standard.string(forKey: PortScanDefaults.rangeKey) ?? PortScanDefaults.range
        return PortScanOptions(
            host: host,
            ports: (try? PortRange(validating: range)) ?? .all,
            timeout: try? ProbeTimeout.parse(PortScanDefaults.timeoutText))
    }
}
