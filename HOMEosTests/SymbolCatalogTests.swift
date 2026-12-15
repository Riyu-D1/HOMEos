import Testing
import HomeCore
@testable import HOMEos

/// Verifies the SF Symbol catalog: total mapping over every `CapabilityKind`,
/// iPadOS-15-safe names only, filled-on/outline-off pair structure, status
/// symbol completeness and the forbidden post-iOS-15 symbol rules.
struct SymbolCatalogTests {

    /// Every symbol name the catalog can produce, across capability specs in
    /// both pair positions, status symbols, helper outputs and endpoint glyphs.
    private var allCatalogNames: [String] {
        var names: [String] = []
        for kind in CapabilityKind.allCases {
            let spec = SymbolCatalog.spec(for: kind)
            names.append(spec.activeName)
            names.append(spec.inactiveName)
        }
        for spec in SymbolCatalog.status.all {
            names.append(spec.activeName)
            names.append(spec.inactiveName)
        }
        names.append(SymbolCatalog.lightPresence.activeName)
        names.append(SymbolCatalog.lightPresence.inactiveName)
        names.append(SymbolCatalog.schedule.activeName)
        names.append(SymbolCatalog.schedule.inactiveName)
        names.append(SymbolCatalog.brightnessLowEndpoint)
        names.append(SymbolCatalog.brightnessHighEndpoint)
        for percent in stride(from: 0, through: 100, by: 1) {
            names.append(SymbolCatalog.batterySymbolName(percent: percent))
            names.append(SymbolCatalog.batterySymbolName(percent: percent, isCharging: true))
        }
        return names
    }

    // MARK: Completeness

    @Test func everyCapabilityKindHasAMapping() {
        // CapabilityKind is CaseIterable: a missing case fails compilation of
        // the catalog switch, and this test proves the mapping is total and
        // non-empty for every case at runtime.
        #expect(CapabilityKind.allCases.count == 21)
        for kind in CapabilityKind.allCases {
            let spec = SymbolCatalog.spec(for: kind)
            #expect(!spec.activeName.isEmpty)
            #expect(!spec.inactiveName.isEmpty)
            #expect(!spec.availability.isEmpty)
        }
    }

    @Test func documentedsSymbolsMatchGroundwork() {
        // Spot-check the exact documented mapping table.
        #expect(SymbolCatalog.spec(for: .power).activeName == "power")
        #expect(SymbolCatalog.spec(for: .brightness).activeName == "light.max")
        #expect(SymbolCatalog.spec(for: .colorHSV).activeName == "paintpalette.fill")
        #expect(SymbolCatalog.spec(for: .colorTemperature).activeName == "thermometer.sun.fill")
        #expect(SymbolCatalog.spec(for: .lightEffect).activeName == "sparkles")
        #expect(SymbolCatalog.spec(for: .thermostat).activeName == "thermometer.sun.fill")
        #expect(SymbolCatalog.spec(for: .heatingBoost).activeName == "flame.circle.fill")
        #expect(SymbolCatalog.spec(for: .heatOnDemand).activeName == "flame.fill")
        #expect(SymbolCatalog.spec(for: .hotWater).activeName == "drop.fill")
        #expect(SymbolCatalog.spec(for: .camera).activeName == "camera.fill")
        #expect(SymbolCatalog.spec(for: .temperatureSensor).inactiveName == "thermometer.sun")
        #expect(SymbolCatalog.spec(for: .humiditySensor).activeName == "humidity.fill")
        #expect(SymbolCatalog.spec(for: .dingEvents).activeName == "bell.fill")
        #expect(SymbolCatalog.spec(for: .energyMetering).activeName == "bolt.circle.fill")
        #expect(SymbolCatalog.spec(for: .contactSensor).activeName == "rectangle.split.2x1.fill")
        #expect(SymbolCatalog.spec(for: .cameraLight).activeName == "flashlight.on.fill")
        #expect(SymbolCatalog.spec(for: .siren).activeName == "speaker.wave.3.fill")
    }

    @Test func statusSymbolsMatchGroundwork() {
        let status = SymbolCatalog.status
        #expect(status.readySuccess.activeName == "checkmark.circle.fill")
        #expect(status.warningDegraded.activeName == "exclamationmark.triangle.fill")
        #expect(status.criticalUnsupported.activeName == "xmark.octagon.fill")
        #expect(status.authenticationRequired.activeName == "key.fill")
        #expect(status.staleHistoryDelayed.activeName == "clock.fill")
        #expect(status.refresh.activeName == "arrow.clockwise")
        #expect(status.settings.activeName == "gearshape.fill")
        #expect(status.add.activeName == "plus")
        #expect(status.moreMenu.activeName == "ellipsis")
        #expect(status.information.activeName == "info.circle.fill")
        #expect(status.unknownFallback.activeName == "questionmark.circle.fill")
        #expect(status.connectivityOnline.activeName == "wifi")
        #expect(status.connectivityOffline.activeName == "wifi.slash")
        #expect(status.connectivityDegraded.activeName == "wifi.exclamationmark")
        #expect(status.all.count == 14)
    }

    // MARK: iPadOS 15 safety

    @Test func availabilityFloorIsNoLaterThanIPadOS150() {
        for kind in CapabilityKind.allCases {
            let availability = SymbolCatalog.spec(for: kind).availability
            let parts = availability.split(separator: ".").compactMap { Int($0) }
            #expect(parts.count == 2, "availability \(availability) must be major.minor metadata")
            guard parts.count == 2 else { continue }
            let major = parts[0]
            let minor = parts[1]
            // The deployment floor is exactly 15.0: a symbol introduced in
            // iPadOS 15.1 or later is NOT safe even though its major version
            // is 15, so the floor rejects anything past 15.0.x.
            let isWithinFloor = major < 15 || (major == 15 && minor == 0)
            #expect(isWithinFloor, "\(kind) availability \(availability) is later than iPadOS 15.0")
        }
    }

    @Test func availabilityFloorLogicRejects151AndAccepts150() {
        // Pin the comparison itself so a regression to major-only checking
        // fails loudly: 15.1 must be rejected while 13.x–15.0.x pass.
        func withinFloor(_ availability: String) -> Bool {
            let parts = availability.split(separator: ".").compactMap { Int($0) }
            guard parts.count == 2 else { return false }
            return parts[0] < 15 || (parts[0] == 15 && parts[1] == 0)
        }
        #expect(withinFloor("13.0"))
        #expect(withinFloor("14.0"))
        #expect(withinFloor("15.0"))
        #expect(!withinFloor("15.1"))
        #expect(!withinFloor("15.4"))
        #expect(!withinFloor("16.0"))
        #expect(!withinFloor("17.0"))
    }

    @Test func noForbiddenPostIPadOS15SymbolsAnywhere() {
        for name in allCatalogNames {
            #expect(
                !SymbolCatalog.isForbiddenOnIPadOS15(name),
                "catalog must not produce forbidden symbol \(name)"
            )
        }
    }

    @Test func forbiddenRulesCatchDocumentedCases() {
        // Enumerated iPadOS 16/17-era symbols.
        for forbidden in [
            "door.left.hand.open", "sensor.fill", "water.waves", "heater.vertical",
            "lightbulb.led", "fan.fill", "lightbulb.min", "lightbulb.max"
        ] {
            #expect(SymbolCatalog.isForbiddenOnIPadOS15(forbidden))
        }
        // gauge.* family excluded by prefix.
        #expect(SymbolCatalog.isForbiddenOnIPadOS15("gauge.low"))
        #expect(SymbolCatalog.isForbiddenOnIPadOS15("gauge.with.dots.needle.33percent"))
        // iOS 17-era battery renames.
        #expect(SymbolCatalog.isForbiddenOnIPadOS15("battery.25percent"))
        #expect(SymbolCatalog.isForbiddenOnIPadOS15("battery.100percent"))
        // Documented safe symbols are not caught.
        #expect(!SymbolCatalog.isForbiddenOnIPadOS15("battery.100"))
        #expect(!SymbolCatalog.isForbiddenOnIPadOS15("battery.100.bolt"))
        #expect(!SymbolCatalog.isForbiddenOnIPadOS15("lightbulb.fill"))
    }

    // MARK: Pair structure

    @Test func filledOnOutlineOffPairsWhereAvailable() {
        // Documented pairs resolve distinct filled/outline variants.
        let paired: [CapabilityKind] = [
            .colorTemperature, .thermostat, .temperatureSensor,
            .heatOnDemand, .hotWater, .camera, .dingEvents,
            .motionSensor, .motionEvents, .energyMetering, .cameraLight
        ]
        for kind in paired {
            let spec = SymbolCatalog.spec(for: kind)
            #expect(spec.hasDistinctPair, "\(kind) should have a filled/outline pair")
            #expect(spec.name(isActive: true) == spec.activeName)
            #expect(spec.name(isActive: false) == spec.inactiveName)
        }
        // Pair-less entries fall back to a single glyph in both states.
        let unpaired: [CapabilityKind] = [
            .power, .brightness, .colorHSV, .lightEffect, .heatingBoost,
            .humiditySensor, .battery, .connectivity, .contactSensor, .siren
        ]
        for kind in unpaired {
            let spec = SymbolCatalog.spec(for: kind)
            #expect(!spec.hasDistinctPair, "\(kind) unexpectedly gained a pair — review availability")
            #expect(spec.name(isActive: true) == spec.name(isActive: false))
        }
    }

    @Test func filledVariantsUseFillSuffix() {
        // Structural sanity: where a filled/outline pair exists, the active
        // variant is the filled form and the inactive variant is not. The
        // cameraLight pair is exempt: it is an on/off pair
        // (`flashlight.on.fill`/`flashlight.off.fill`) rather than a
        // fill/outline pair.
        for kind in CapabilityKind.allCases where kind != .cameraLight {
            let spec = SymbolCatalog.spec(for: kind)
            if spec.hasDistinctPair {
                #expect(spec.activeName.hasSuffix(".fill"))
                #expect(!spec.inactiveName.hasSuffix(".fill"))
            }
        }
        #expect(SymbolCatalog.spec(for: .cameraLight).activeName == "flashlight.on.fill")
        #expect(SymbolCatalog.spec(for: .cameraLight).inactiveName == "flashlight.off.fill")
    }

    @Test func renderingGuidanceDefaultsToMonochrome() {
        for kind in CapabilityKind.allCases {
            #expect(SymbolCatalog.spec(for: kind).renderingGuidance == .monochrome)
        }
        for spec in SymbolCatalog.status.all {
            #expect(spec.renderingGuidance == .monochrome)
        }
    }

    // MARK: Battery levels

    @Test func batteryLevelRoundingUsesLegacyNames() {
        #expect(SymbolCatalog.batterySymbolName(percent: 0) == "battery.0")
        #expect(SymbolCatalog.batterySymbolName(percent: 12) == "battery.0")
        #expect(SymbolCatalog.batterySymbolName(percent: 13) == "battery.25")
        #expect(SymbolCatalog.batterySymbolName(percent: 37) == "battery.25")
        #expect(SymbolCatalog.batterySymbolName(percent: 38) == "battery.50")
        #expect(SymbolCatalog.batterySymbolName(percent: 62) == "battery.50")
        #expect(SymbolCatalog.batterySymbolName(percent: 63) == "battery.75")
        #expect(SymbolCatalog.batterySymbolName(percent: 87) == "battery.75")
        #expect(SymbolCatalog.batterySymbolName(percent: 88) == "battery.100")
        #expect(SymbolCatalog.batterySymbolName(percent: 100) == "battery.100")
        #expect(SymbolCatalog.batterySymbolName(percent: 50, isCharging: true) == "battery.100.bolt")
        // Inputs are clamped rather than crashing or producing invalid names.
        #expect(SymbolCatalog.batterySymbolName(percent: -5) == "battery.0")
        #expect(SymbolCatalog.batterySymbolName(percent: 250) == "battery.100")
    }

    // MARK: Documented adjunct symbols

    @Test func lightPresenceAndEndpoints() {
        #expect(SymbolCatalog.lightPresence.activeName == "lightbulb.fill")
        #expect(SymbolCatalog.lightPresence.inactiveName == "lightbulb")
        #expect(SymbolCatalog.brightnessLowEndpoint == "light.min")
        #expect(SymbolCatalog.brightnessHighEndpoint == "light.max")
    }
}
