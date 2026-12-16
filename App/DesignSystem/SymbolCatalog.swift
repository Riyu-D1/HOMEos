import SwiftUI
import HomeCore

/// Rendering-mode guidance for SF Symbols, per design-system.md section 9.
///
/// Symbols are used in monochrome by default. Hierarchical, palette or
/// multicolor rendering is used only where it improves readability and the
/// exact symbol supports it on iPadOS 15 — verification in SF Symbols 3 and on
/// physical iPadOS 15.8 hardware is an open validation gate, since compile-time
/// acceptance on a modern SDK is not runtime proof.
enum SymbolRenderingGuidance: String, Equatable, Sendable {
    case monochrome
    case hierarchical
    case palette
    case multicolor

    /// The equivalent SwiftUI rendering mode. `SymbolRenderingMode` and
    /// `symbolRenderingMode(_:)` are available since iOS 15.
    var renderingMode: SymbolRenderingMode {
        switch self {
        case .monochrome: return .monochrome
        case .hierarchical: return .hierarchical
        case .palette: return .palette
        case .multicolor: return .multicolor
        }
    }
}

/// An SF Symbol choice with filled-on/outline-off variants where both exist
/// and are iPadOS-15-safe. Symbols are accelerators, never the only meaning:
/// text labels must remain nearby.
struct SymbolSpec: Equatable, Sendable {
    /// Symbol used when a device is on/active — the filled variant where a
    /// filled/outline pair exists.
    var activeName: String
    /// Symbol used when off/inactive — the outline variant where a pair
    /// exists; otherwise identical to `activeName`.
    var inactiveName: String
    /// Documented first iPadOS availability of the symbols used. Every catalog
    /// entry must be available no later than iPadOS 15.0 in at least
    /// monochrome form.
    var availability: String
    var renderingGuidance: SymbolRenderingGuidance = .monochrome
    /// Disambiguation or caution notes carried from the design groundwork.
    var note: String?

    init(active: String, inactive: String? = nil, availability: String, note: String? = nil) {
        self.activeName = active
        self.inactiveName = inactive ?? active
        self.availability = availability
        self.note = note
    }

    func name(isActive: Bool) -> String {
        isActive ? activeName : inactiveName
    }

    var hasDistinctPair: Bool {
        activeName != inactiveName
    }
}

/// SF Symbol catalog mapping every `CapabilityKind` plus common status
/// meanings to iPadOS-15-safe symbol names, following the initial capability
/// mapping in design-system.md section 9 exactly.
///
/// Forbidden post-iPadOS-15 symbols (see `forbiddenSymbolNames`) must never
/// enter this catalog: they either do not exist on the iPadOS 15 runtime or
/// were renamed after iPadOS 15, and missing glyphs degrade silently.
enum SymbolCatalog {

    // MARK: - Capability mapping

    /// Returns the documented symbol spec for a capability kind. The mapping
    /// is total: every `CapabilityKind` case has an entry.
    static func spec(for kind: CapabilityKind) -> SymbolSpec {
        switch kind {
        case .power:
            // `power` has no filled/outline pair.
            return SymbolSpec(active: "power", availability: "13.0")
        case .brightness:
            // The capability glyph is the high endpoint; the slider endpoint
            // pair is exposed separately as `brightnessLowEndpoint`/
            // `brightnessHighEndpoint`.
            return SymbolSpec(active: "light.max", availability: "13.0")
        case .colorHSV:
            return SymbolSpec(active: "paintpalette.fill", availability: "14.0")
        case .colorTemperature:
            return SymbolSpec(
                active: "thermometer.sun.fill",
                inactive: "thermometer.sun",
                availability: "14.0",
                note: "Shared with thermostat because iPadOS 15 lacks a purpose-built thermostat symbol; the visible capability label and control context must disambiguate it."
            )
        case .lightEffect:
            return SymbolSpec(active: "sparkles", availability: "13.0")
        case .thermostat:
            return SymbolSpec(
                active: "thermometer.sun.fill",
                inactive: "thermometer.sun",
                availability: "14.0",
                note: "Reused for colour temperature and thermostat; the visible capability label and control context must disambiguate it."
            )
        case .heatingBoost:
            return SymbolSpec(active: "flame.circle.fill", availability: "15.0")
        case .heatOnDemand:
            return SymbolSpec(active: "flame.fill", inactive: "flame", availability: "13.0")
        case .hotWater:
            return SymbolSpec(active: "drop.fill", inactive: "drop", availability: "14.0")
        case .camera:
            // Preferred over `video.fill`: video/telephony symbols can carry
            // different product meanings.
            return SymbolSpec(active: "camera.fill", inactive: "camera", availability: "13.0")
        case .motionSensor:
            return SymbolSpec(
                active: "figure.walk.circle.fill",
                inactive: "figure.walk",
                availability: "14.0"
            )
        case .temperatureSensor:
            return SymbolSpec(
                active: "thermometer.sun.fill",
                inactive: "thermometer.sun",
                availability: "13.0"
            )
        case .humiditySensor:
            return SymbolSpec(active: "humidity.fill", availability: "15.0")
        case .motionEvents:
            return SymbolSpec(
                active: "figure.walk.circle.fill",
                inactive: "figure.walk",
                availability: "14.0"
            )
        case .dingEvents:
            return SymbolSpec(active: "bell.fill", inactive: "bell", availability: "13.0")
        case .battery:
            // Representative glyph; real rendering uses the legacy level-aware
            // `batterySymbolName(percent:isCharging:)` helper.
            return SymbolSpec(active: "battery.100", availability: "15.0")
        case .connectivity:
            // Reachability meaning is carried by the dedicated connectivity
            // status symbols `wifi`/`wifi.slash`/`wifi.exclamationmark`.
            return SymbolSpec(active: "wifi", availability: "13.0")
        case .energyMetering:
            return SymbolSpec(active: "bolt.circle.fill", inactive: "bolt.circle", availability: "13.0")
        case .contactSensor:
            return SymbolSpec(
                active: "rectangle.split.2x1.fill",
                availability: "14.0",
                note: "Approximate contact-sensor metaphor, not a perfect door/window glyph. Do not upgrade to a newer door symbol unavailable on iPadOS 15."
            )
        case .cameraLight:
            return SymbolSpec(
                active: "flashlight.on.fill",
                inactive: "flashlight.off.fill",
                availability: "13.1"
            )
        case .siren:
            return SymbolSpec(active: "speaker.wave.3.fill", availability: "14.0")
        case .deviceSchedule:
            // `calendar` has no filled/outline pair on iPadOS 15.
            return SymbolSpec(active: "calendar", availability: "13.0")
        case .countdownTimer:
            // `timer` has no filled/outline pair on iPadOS 15.
            return SymbolSpec(active: "timer", availability: "13.0")
        case .awayMode:
            return SymbolSpec(active: "moon.fill", inactive: "moon", availability: "13.0")
        }
    }

    /// The resolved symbol name for a capability kind and activity state.
    static func symbolName(for kind: CapabilityKind, isActive: Bool) -> String {
        spec(for: kind).name(isActive: isActive)
    }

    // MARK: - Documented capability-adjacent symbols

    /// Light/power presence glyphs (device-level accent symbol for lights).
    static let lightPresence = SymbolSpec(
        active: "lightbulb.fill",
        inactive: "lightbulb",
        availability: "13.0"
    )
    /// Pill-slider brightness endpoint symbols.
    static let brightnessLowEndpoint = "light.min"
    static let brightnessHighEndpoint = "light.max"
    /// Whole-week schedule affordance. `calendar` is an iOS-13-era monochrome
    /// symbol and is always accompanied by explicit schedule text.
    static let schedule = SymbolSpec(active: "calendar", availability: "13.0")

    // MARK: - Battery levels

    /// Legacy iPadOS-15-safe battery glyph for a charge level, rounding to the
    /// nearest documented quarter glyph. The iOS 17-era `battery.*percent`
    /// names must never be used on an iPadOS 15 runtime.
    static func batterySymbolName(percent: Int, isCharging: Bool = false) -> String {
        if isCharging {
            return "battery.100.bolt"
        }
        switch min(max(percent, 0), 100) {
        case ..<13:
            return "battery.0"
        case 13..<38:
            return "battery.25"
        case 38..<63:
            return "battery.50"
        case 63..<88:
            return "battery.75"
        default:
            return "battery.100"
        }
    }

    // MARK: - Operational/status symbols

    struct StatusSymbols {
        let readySuccess = SymbolSpec(active: "checkmark.circle.fill", availability: "13.0")
        let warningDegraded = SymbolSpec(active: "exclamationmark.triangle.fill", availability: "13.0")
        let criticalUnsupported = SymbolSpec(active: "xmark.octagon.fill", availability: "13.0")
        let authenticationRequired = SymbolSpec(active: "key.fill", availability: "14.0")
        let staleHistoryDelayed = SymbolSpec(active: "clock.fill", availability: "13.0")
        let refresh = SymbolSpec(active: "arrow.clockwise", availability: "13.0")
        let settings = SymbolSpec(active: "gearshape.fill", availability: "14.0")
        let add = SymbolSpec(active: "plus", availability: "13.0")
        let moreMenu = SymbolSpec(active: "ellipsis", availability: "13.0")
        let information = SymbolSpec(active: "info.circle.fill", availability: "13.0")
        let unknownFallback = SymbolSpec(active: "questionmark.circle.fill", availability: "13.0")
        let connectivityOnline = SymbolSpec(active: "wifi", availability: "13.0")
        let connectivityOffline = SymbolSpec(active: "wifi.slash", availability: "13.0")
        let connectivityDegraded = SymbolSpec(active: "wifi.exclamationmark", availability: "13.0")

        /// Every operational/status symbol, for completeness tests.
        var all: [SymbolSpec] {
            [
                readySuccess, warningDegraded, criticalUnsupported, authenticationRequired,
                staleHistoryDelayed, refresh, settings, add, moreMenu, information,
                unknownFallback, connectivityOnline, connectivityOffline, connectivityDegraded
            ]
        }
    }

    static let status = StatusSymbols()

    // MARK: - Forbidden post-iPadOS-15 symbols

    /// Symbols that must never be referenced: they are iPadOS 16/17-era glyphs
    /// or renamed families unavailable on the iPadOS 15 runtime. `gauge.*` is
    /// mostly post-15 as well and is excluded by prefix rather than enumeration.
    static let forbiddenSymbolNames: [String] = [
        "door.left.hand.open",
        "sensor.fill",
        "water.waves",
        "heater.vertical",
        "lightbulb.led",
        "fan.fill",
        "lightbulb.min",
        "lightbulb.max",
        "battery.0percent",
        "battery.25percent",
        "battery.50percent",
        "battery.75percent",
        "battery.100percent"
    ]

    /// True when a symbol name is forbidden on the iPadOS 15 runtime, either
    /// because it is an enumerated iPadOS 16/17-era glyph, a `gauge.*` family
    /// member or an iOS 17-era `battery.*percent` rename.
    static func isForbiddenOnIPadOS15(_ name: String) -> Bool {
        if forbiddenSymbolNames.contains(name) { return true }
        if name.hasPrefix("gauge") { return true }
        if name.hasPrefix("battery.") && name.hasSuffix("percent") { return true }
        return false
    }
}

extension Image {
    /// Design-system symbol image with the catalog's rendering guidance.
    /// Tiles render symbols at the fixed owner size of 22 pt and detail views
    /// at 32 pt; no SF Symbol animation effects or `SymbolEffect` APIs may be
    /// used on the iPadOS 15 target.
    init(spec: SymbolSpec, isActive: Bool) {
        self.init(systemName: spec.name(isActive: isActive))
    }
}
