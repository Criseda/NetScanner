import Foundation

/// What to call a device that has no hostname: "Espressif device", after
/// its manufacturer, or else its kind: "Phone".
///
/// Only for showing. It is not a name the device has, so it is never
/// copied, exported or sorted by. The rule is the same as in the Windows
/// app (`DeviceName.cs`), so that a device has one name in both.
public enum DeviceName {
    /// Forms of company, which only make a name longer: "Sagemcom
    /// Broadband SAS". Lowercase and without dots and slashes, as in
    /// "Co." and "A/S".
    private static let companyForms: Set<String> = [
        "inc", "incorporated", "incorporation", "corp", "corporation", "corporate", "co", "company", "llc", "lp",
        "ltd", "limited", "private", "pvt", "pte", "pty", "plc",
        "gmbh", "ag", "kg", "bv", "nv", "sa", "sas", "sarl", "srl", "spa", "ab", "as", "aps", "oy", "oyj", "kk",
    ]

    /// `kindLabel` is for a device without a known manufacturer.
    public static func withoutHostname(vendor: String?, kindLabel: String) -> String {
        guard let vendor, isManufacturer(vendor) else { return kindLabel }

        let name = shortened(vendor.trimmingCharacters(in: .whitespacesAndNewlines))
        // Huawei's devices are made by "Huawei Device Co., Ltd.".
        return name.lowercased().hasSuffix(" device")
            ? name : String(localized: "\(name) device", bundle: .module)
    }

    /// Whether `vendor` names one. "Private" is what the register says when
    /// the manufacturer is not disclosed.
    static func isManufacturer(_ vendor: String?) -> Bool {
        let name = vendor?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return !name.isEmpty && name != "private"
    }

    /// "Salcomp (Shenzhen) CO., LTD." as "Salcomp".
    private static func shortened(_ vendor: String) -> String {
        let end = vendor.firstIndex { $0 == "," || $0 == "(" } ?? vendor.endIndex
        let start = end > vendor.startIndex ? vendor[..<end] : vendor[...]
        var words = start.split(separator: " ")
        while words.count > 1, let last = words.last, addsNothing(last) {
            words.removeLast()
        }
        return words.joined(separator: " ")
    }

    private static func addsNothing(_ word: Substring) -> Bool {
        word == "&" || word == "-" || companyForms.contains(word.filter(\.isLetter).lowercased())
    }
}
