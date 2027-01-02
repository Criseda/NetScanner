import Testing

@testable import NetScannerKit

@Suite("The subnet offered for a scan")
struct SubnetOfferTests {
    private let wifi = LocalNetwork(
        subnet: Subnet(address: IPv4(192, 168, 1, 0), prefixLength: 24), address: IPv4(192, 168, 1, 20),
        interfaceName: "en0", displayName: "Wi-Fi", isPrimary: true)
    private let cable = LocalNetwork(
        subnet: Subnet(address: IPv4(10, 0, 0, 0), prefixLength: 20), address: IPv4(10, 0, 0, 7),
        interfaceName: "en5", displayName: "Ethernet", isPrimary: false)

    @Test(arguments: [
        ("10.0.0.0/20", true, "10.0.0.0/20"),  // Still on it.
        ("192.168.68.0/24", true, "192.168.1.0/24"),  // Was on it, and is not any more.
        ("192.168.68.0/24", false, "192.168.68.0/24"),  // Typed by the user.
        ("", false, "192.168.1.0/24"),
    ])
    func offersTheSavedSubnetUnlessTheMacLeftIt(saved: String, wasAttached: Bool, expected: String) {
        #expect(SubnetOffer.subnet(saved: saved, wasAttached: wasAttached, networks: [wifi, cable]) == expected)
    }

    @Test(arguments: [
        ("192.168.68.0/24", "10.0.0.0/24", "10.0.0.0/24"),  // Leave the field as it is.
        ("192.168.68.0/24", "", "192.168.68.0/24"),
        ("", "", ""),
    ])
    func offersNothingNewWithoutANetwork(saved: String, current: String, expected: String) {
        #expect(SubnetOffer.subnet(saved: saved, wasAttached: true, networks: [], current: current) == expected)
    }

    @Test(arguments: [
        ("192.168.1.0/24", true), ("192.168.1.20/24", true), ("192.168.1.0/25", false),
        ("192.168.2.0/24", false), ("not a subnet", false),
    ])
    func knowsTheAttachedNetworks(text: String, expected: Bool) {
        #expect(SubnetOffer.isAttached(text, to: [wifi, cable]) == expected)
    }

    @Test(arguments: [
        ("192.168.1.0/24", true), ("192.168.1.0/25", false), ("192.168.2.0/24", false),
        ("10.0.0.0/20", true), ("172.16.0.0/16", false),  // Too large to scan unasked.
    ])
    func rescansOnlyAnAttachedNetworkOfModestSize(text: String, expected: Bool) {
        let campus = LocalNetwork(
            subnet: Subnet(address: IPv4(172, 16, 0, 0), prefixLength: 16), address: IPv4(172, 16, 3, 4),
            interfaceName: "en7", displayName: "Ethernet", isPrimary: false)
        #expect(SubnetOffer.mayRescan(text, on: [wifi, cable, campus]) == expected)
    }
}
