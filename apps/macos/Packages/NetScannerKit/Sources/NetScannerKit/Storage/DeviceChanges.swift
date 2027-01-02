import Foundation

/// Compares a finished scan with what was known of the network. The
/// Windows app follows the same rules, and `protocol/device-changes.json`
/// has examples for both.
enum DeviceChanges {
    /// Sets `firstSeen` of what was found, and returns the known devices
    /// of the range that were not.
    ///
    /// - Parameters:
    ///   - known: The devices of this range so far, those that the last
    ///     scan saw first.
    ///   - elsewhere: Devices known from scans of other ranges of the same
    ///     network.
    ///   - wasLookedAt: Whether an earlier scan would have found a device
    ///     at this address. If not, one that was never seen there says
    ///     nothing.
    static func apply(
        to found: inout [SavedDevice], known: [SavedDevice], elsewhere: [SavedDevice],
        wasLookedAt: (SavedDevice) -> Bool, now: Date
    ) -> [SavedDevice] {
        let shared = sharedMACs(found).union(sharedMACs(known))
        let here = match(Array(found.indices), of: found, with: known, sharedMACs: shared)
        let there = match(
            found.indices.filter { here[$0] == nil }, of: found, with: elsewhere, sharedMACs: shared)

        for index in found.indices {
            let before = here[index].map { known[$0] } ?? there[index].map { elsewhere[$0] }
            found[index].earlierMACAddress = found[index].mac == nil ? before?.lastKnownMAC : nil
            found[index].firstSeen =
                if let before { before.firstSeen } else if wasLookedAt(found[index]) { now } else { nil }
        }

        return missing(known, in: found, matches: here)
    }

    /// The known devices that are not among the found ones.
    static func missing(_ known: [SavedDevice], in found: [SavedDevice]) -> [SavedDevice] {
        let shared = sharedMACs(found).union(sharedMACs(known))
        return missing(
            known, in: found, matches: match(Array(found.indices), of: found, with: known, sharedMACs: shared))
    }

    private static func missing(
        _ known: [SavedDevice], in found: [SavedDevice], matches: [Int: Int]
    ) -> [SavedDevice] {
        // Nothing but its address is known of some. If that answered, it
        // is not missing.
        let answered = Set(found.map(\.ip))
        let seen = Set(matches.values)
        return known.indices.filter {
            !seen.contains($0) && !(known[$0].lastKnownMAC == nil && answered.contains(known[$0].ip))
        }.map { known[$0] }
    }

    /// Finds the known device that each found one is, both by index. The
    /// MAC address decides when both are known, as IP addresses change
    /// hands. One that several addresses have does not tell them apart: a
    /// Wi-Fi repeater can answer with its own for every device behind it.
    /// A found device is one known one at most, or another that had its
    /// address would be lost.
    private static func match(
        _ indices: [Int], of found: [SavedDevice], with known: [SavedDevice], sharedMACs: Set<String>
    ) -> [Int: Int] {
        var byMAC: [String: Int] = [:]
        for (index, device) in known.enumerated() {
            if let mac = device.lastKnownMAC, !sharedMACs.contains(mac), byMAC[mac] == nil { byMAC[mac] = index }
        }
        var matches: [Int: Int] = [:]
        for index in indices {
            if let mac = found[index].mac, let same = byMAC[mac] { matches[index] = same }
        }

        var taken = Set(matches.values)
        let byIP = Dictionary(grouping: known.indices, by: { known[$0].ip })
        for index in indices where matches[index] == nil {
            let same = byIP[found[index].ip]?.first {
                !taken.contains($0) && !HostPlace.areDifferent(known[$0].lastKnownMAC, found[index].mac)
            }
            guard let same else { continue }
            matches[index] = same
            taken.insert(same)
        }
        return matches
    }

    private static func sharedMACs(_ devices: [SavedDevice]) -> Set<String> {
        let counts = Dictionary(grouping: devices.compactMap(\.mac), by: { $0 })
        return Set(counts.filter { $0.value.count > 1 }.keys)
    }
}

extension SavedDevice {
    /// To compare: the same one can be written in capitals.
    fileprivate var mac: String? { macAddress.flatMap { $0.isEmpty ? nil : $0.lowercased() } }

    fileprivate var lastKnownMAC: String? { mac ?? earlierMACAddress }
}
