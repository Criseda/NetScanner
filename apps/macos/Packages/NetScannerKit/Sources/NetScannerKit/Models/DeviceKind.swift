import Foundation

/// What kind of device a host is, from the engine's `host_detail.kind`.
///
/// The engine works it out and keeps the ids stable; this app only
/// chooses the words and the symbol, as with ``PortCategory``. An id
/// this build does not know yet is shown capitalized, with the symbol
/// of an unknown device.
public enum DeviceKind: Hashable, Sendable {
    case router, tv, speaker, console, camera, nas, computer, tablet, phone, printer, home
    case other(String)

    public init?(engineValue: String?) {
        guard let engineValue, !engineValue.isEmpty else { return nil }
        self =
            switch engineValue {
            case "router": .router
            case "tv": .tv
            case "speaker": .speaker
            case "console": .console
            case "camera": .camera
            case "nas": .nas
            case "computer": .computer
            case "tablet": .tablet
            case "phone": .phone
            case "printer": .printer
            case "home": .home
            default: .other(engineValue)
            }
    }

    /// The engine's id, which stays the same in every language.
    public var engineValue: String {
        switch self {
        case .router: "router"
        case .tv: "tv"
        case .speaker: "speaker"
        case .console: "console"
        case .camera: "camera"
        case .nas: "nas"
        case .computer: "computer"
        case .tablet: "tablet"
        case .phone: "phone"
        case .printer: "printer"
        case .home: "home"
        case .other(let id): id
        }
    }

    public var label: String {
        switch self {
        case .router: String(localized: "Router", bundle: .module)
        case .tv: String(localized: "TV", bundle: .module)
        case .speaker: String(localized: "Speaker", bundle: .module)
        case .console: String(localized: "Game console", bundle: .module)
        case .camera: String(localized: "Camera", bundle: .module)
        case .nas: String(localized: "Network storage", bundle: .module)
        case .computer: String(localized: "Computer", bundle: .module)
        case .tablet: String(localized: "Tablet", bundle: .module)
        case .phone: String(localized: "Phone", bundle: .module)
        case .printer: String(localized: "Printer", bundle: .module)
        case .home: String(localized: "Smart home", bundle: .module)
        case .other(let id): id.prefix(1).uppercased() + id.dropFirst()
        }
    }

    /// An SF Symbol name, so a list of devices can be read by eye.
    public var symbolName: String {
        switch self {
        case .router: "wifi.router"
        case .tv: "tv"
        case .speaker: "hifispeaker"
        case .console: "gamecontroller"
        case .camera: "web.camera"
        case .nas: "externaldrive.connected.to.line.below"
        case .computer: "desktopcomputer"
        case .tablet: "ipad"
        case .phone: "iphone"
        case .printer: "printer"
        case .home: "homekit"
        case .other: Self.unknownSymbolName
        }
    }

    /// For a device whose kind nobody knows.
    public static var unknownLabel: String { String(localized: "Unknown device", bundle: .module) }

    /// For a device whose kind nobody knows.
    public static let unknownSymbolName = "questionmark.square.dashed"
}
