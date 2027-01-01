import Foundation

struct HiveMappedDevice: Sendable {
    var device: Device
    var productID: String
    var productType: String
    var linkedDeviceID: String?
    var temperatureUnit: String
}

enum HiveDeviceMapper {
    static func devices(from response: JSONValue, integrationID: IntegrationID) -> [HiveMappedDevice] {
        let products = dictionaryByID(response["products"])
        let linkedDevices = dictionaryByID(response["devices"])
        let temperatureUnit = response["user"]?["temperatureUnit"]?.stringValue ?? "C"
        var mapped: [HiveMappedDevice] = []

        for productID in products.keys.sorted() {
            guard let product = products[productID], let type = product["type"]?.stringValue else { continue }
            guard supportedProductTypes.contains(type) else { continue }
            if product["isGroup"]?.boolValue == true && type != "heating" && type != "trvcontrol" { continue }
            if type.hasSuffix("light") && product["props"]?["model"]?.stringValue == "SIREN001" { continue }
            let linked = linkedDevice(for: product, type: type, devices: linkedDevices)
            guard let device = map(product: product, type: type, linkedDevice: linked, integrationID: integrationID, temperatureUnit: temperatureUnit) else { continue }
            mapped.append(HiveMappedDevice(
                device: device,
                productID: productID,
                productType: type,
                linkedDeviceID: linked?["id"]?.stringValue,
                temperatureUnit: temperatureUnit
            ))
        }
        return mapped
    }

    static let supportedProductTypes: Set<String> = [
        "heating", "trvcontrol", "hotwater",
        "warmwhitelight", "tuneablelight", "colourtuneablelight",
        "activeplug", "motionsensor", "contactsensor"
    ]

    private static func map(product: JSONValue, type: String, linkedDevice: JSONValue?, integrationID: IntegrationID, temperatureUnit: String) -> Device? {
        guard let productID = product["id"]?.stringValue else { return nil }
        let props = product["props"] ?? .null
        let state = product["state"] ?? .null
        let linkedProps = linkedDevice?["props"] ?? .null
        let online = linkedProps["online"]?.boolValue ?? props["online"]?.boolValue ?? false
        var capabilities: [Capability] = [.connectivity(ConnectivityCapability())]
        var values: [StateKey: StateValue] = [.online: .bool(online)]
        var metadata: [String: String] = [
            "hive.productID": productID,
            "hive.productType": type
        ]

        switch type {
        case "heating", "trvcontrol":
            let minimum = props["minHeat"]?.doubleValue.map { temperatureToCelsius($0, unit: temperatureUnit) } ?? 5
            let maximum = props["maxHeat"]?.doubleValue.map { temperatureToCelsius($0, unit: temperatureUnit) } ?? 32
            let validTemperatureRange = DeviceCapabilityBounds.isValidIncreasing(minimum, maximum)
            if validTemperatureRange {
                capabilities.append(.thermostat(ThermostatCapability(minimumCelsius: minimum, maximumCelsius: maximum)))
                if hasCapability(props, "BOOST") {
                    capabilities.append(.heatingBoost(HeatingBoostCapability(maximumMinutes: 360, minimumCelsius: minimum, maximumCelsius: maximum)))
                }
            } else {
                // Preserve the capability so the detail surface can show an
                // explicit unavailable control; the UI never constructs a
                // slider from these invalid bounds.
                capabilities.append(.thermostat(ThermostatCapability(minimumCelsius: minimum, maximumCelsius: maximum)))
                metadata["homeos.capabilityUnavailable.thermostat"] = "The heating zone reported an invalid temperature range."
            }
            if type == "heating", let autoBoost = props["autoBoost"]?.objectValue {
                capabilities.append(.heatOnDemand(HeatOnDemandCapability()))
                // `state.autoBoost` is the user-facing feature setting
                // (ENABLED/DISABLED); `props.autoBoost.active` only means a
                // heat-on-demand boost is firing right now. The owner's live
                // account shows state=ENABLED with active=false while idle,
                // so treating `active` as the setting would falsely report
                // heat on demand as switched off. `active` remains the
                // fallback for products that do not echo the setting in
                // state, where a firing boost at least proves enablement.
                if let setting = state["autoBoost"]?.stringValue {
                    values[.heatOnDemandEnabled] = .bool(setting == "ENABLED")
                } else if let active = autoBoost["active"]?.boolValue {
                    values[.heatOnDemandEnabled] = .bool(active)
                }
            }
            if let current = props["temperature"]?.doubleValue {
                values[.temperatureCelsius] = .double(roundTemperature(temperatureToCelsius(current, unit: temperatureUnit)))
            }
            if let target = state["target"]?.doubleValue ?? state["heat"]?.doubleValue {
                values[.targetTemperatureCelsius] = .double(roundTemperature(temperatureToCelsius(target, unit: temperatureUnit)))
            }
            values[.thermostatMode] = .string(heatingMode(product: product))
            if let working = props["working"]?.boolValue {
                values[.heatingAction] = .string(working ? HeatingAction.heating.rawValue : HeatingAction.idle.rawValue)
            } else {
                values[.heatingAction] = .string(HeatingAction.unknown.rawValue)
            }
            if let boost = state["boost"]?.intValue {
                values[.boostRemainingMinutes] = .int(boost)
            }
        case "hotwater":
            capabilities.append(.hotWater(HotWaterCapability(supportsBoost: hasCapability(props, "BOOST"))))
            values[.hotWaterMode] = .string(hotWaterMode(product: product))
            if let boost = state["boost"]?.intValue {
                values[.boostRemainingMinutes] = .int(boost)
            }
        case "warmwhitelight", "tuneablelight", "colourtuneablelight":
            capabilities.append(.power(PowerCapability()))
            capabilities.append(.brightness(BrightnessCapability(minimumPercent: 1, maximumPercent: 100)))
            if type != "warmwhitelight" {
                let range = colourTemperatureRange(props: props)
                if DeviceCapabilityBounds.isValidIncreasing(range.minimum, range.maximum) {
                    capabilities.append(.colorTemperature(ColorTemperatureCapability(minimumKelvin: range.minimum, maximumKelvin: range.maximum)))
                } else {
                    capabilities.append(.colorTemperature(ColorTemperatureCapability(minimumKelvin: range.minimum, maximumKelvin: range.maximum)))
                    metadata["homeos.capabilityUnavailable.colorTemperature"] = "This light reported an invalid colour-temperature range."
                }
            }
            if type == "colourtuneablelight" {
                capabilities.append(.colorHSV(ColorHSVCapability()))
            }
            values[.power] = .bool(state["status"]?.stringValue == "ON")
            if let brightness = state["brightness"]?.intValue {
                values[.brightnessPercent] = .int(brightness)
            }
            let colourMode = state["colourMode"]?.stringValue
            if type != "colourtuneablelight" || colourMode != "COLOUR" {
                if let kelvin = state["colourTemperature"]?.intValue {
                    values[.colorTemperatureKelvin] = .int(kelvin)
                }
            }
            if type != "colourtuneablelight" || colourMode == "COLOUR" {
                if let hue = state["hue"]?.intValue {
                    values[.hueDegrees] = .int(hue)
                }
                if let saturation = state["saturation"]?.intValue {
                    values[.saturationPercent] = .int(saturation)
                }
            }
        case "activeplug":
            capabilities.append(.power(PowerCapability()))
            values[.power] = .bool(state["status"]?.stringValue == "ON")
            if props["powerConsumption"] != nil {
                capabilities.append(.energyMetering(EnergyMeteringCapability(measurementKeys: ["currentPowerWatts"])))
                if let watts = props["powerConsumption"]?.doubleValue {
                    values[.energyWatts] = .double(watts)
                }
            }
        case "motionsensor":
            capabilities.append(.motionSensor(MotionSensorCapability()))
            if let motion = props["motion"]?["status"]?.boolValue {
                values[.motionDetected] = .bool(motion)
            }
        case "contactsensor":
            capabilities.append(.contactSensor(ContactSensorCapability()))
            values[.contactOpen] = .bool(props["status"]?.stringValue == "OPEN")
        default:
            return nil
        }

        if linkedProps["battery"] != nil {
            capabilities.append(.battery(BatteryCapability()))
            if let battery = linkedProps["battery"]?.intValue {
                values[.batteryPercent] = .int(battery)
            }
        }
        if let signal = linkedProps["signal"]?.intValue {
            values[.signalStrength] = .int(signal)
        }

        if let linkedID = linkedDevice?["id"]?.stringValue {
            metadata["hive.deviceID"] = linkedID
        }
        if let mode = state["mode"]?.stringValue {
            metadata["hive.rawMode"] = mode
        }
        if let colourMode = state["colourMode"]?.stringValue {
            metadata["hive.colourMode"] = colourMode
        }

        let model = linkedProps["model"]?.stringValue ?? props["model"]?.stringValue
        let firmware = linkedProps["version"]?.stringValue ?? props["version"]?.stringValue
        let manufacturer = linkedProps["manufacturer"]?.stringValue ?? props["manufacturer"]?.stringValue ?? "Hive"
        let deviceID = DeviceID(integrationID: integrationID, nativeID: productID)
        return Device(
            id: deviceID,
            integrationID: integrationID,
            nativeID: productID,
            name: displayName(product: product, linkedDevice: linkedDevice),
            manufacturer: manufacturer,
            model: model,
            firmwareVersion: firmware,
            capabilities: uniqueCapabilities(capabilities),
            state: DeviceState(values: values, updatedAt: Date(), isReachable: online, source: "hive.cloud"),
            connectivity: online ? .online : .offline,
            metadata: metadata
        )
    }

    private static func linkedDevice(for product: JSONValue, type: String, devices: [String: JSONValue]) -> JSONValue? {
        if type == "heating" || type == "hotwater" {
            guard let zone = product["props"]?["zone"]?.stringValue else { return nil }
            return devices.values.first { device in
                guard let deviceType = device["type"]?.stringValue, deviceType == "thermostatui" || deviceType == "trv" else { return false }
                return device["props"]?["zone"]?.stringValue == zone
            }
        }
        if type == "trvcontrol", let trvID = product["props"]?["trvs"]?.arrayValue?.first?.stringValue {
            return devices[trvID]
        }
        guard let id = product["id"]?.stringValue else { return nil }
        return devices[id]
    }

    private static func dictionaryByID(_ value: JSONValue?) -> [String: JSONValue] {
        guard let array = value?.arrayValue else { return [:] }
        var result: [String: JSONValue] = [:]
        for item in array {
            if let id = item["id"]?.stringValue {
                result[id] = item
            }
        }
        return result
    }

    private static func heatingMode(product: JSONValue) -> String {
        let mode = product["state"]?["mode"]?.stringValue ?? "OFF"
        if mode == "BOOST" {
            return ThermostatMode.manual.rawValue
        }
        switch mode {
        case "SCHEDULE": return ThermostatMode.schedule.rawValue
        case "MANUAL": return ThermostatMode.manual.rawValue
        default: return ThermostatMode.off.rawValue
        }
    }

    private static func hotWaterMode(product: JSONValue) -> String {
        var mode = product["state"]?["mode"]?.stringValue ?? "OFF"
        if mode == "BOOST" {
            mode = product["props"]?["previous"]?["mode"]?.stringValue ?? "OFF"
        }
        switch mode {
        case "SCHEDULE": return HotWaterMode.schedule.rawValue
        case "MANUAL", "ON": return HotWaterMode.manual.rawValue
        default: return HotWaterMode.off.rawValue
        }
    }

    private static func hasCapability(_ props: JSONValue, _ capability: String) -> Bool {
        props["capabilities"]?.arrayValue?.contains { $0.stringValue == capability } == true
    }

    private static func colourTemperatureRange(props: JSONValue) -> (minimum: Int, maximum: Int) {
        let minimum = props["colourTemperature"]?["min"]?.intValue ?? 2700
        let maximum = props["colourTemperature"]?["max"]?.intValue ?? 6500
        return (minimum, maximum)
    }

    private static func temperatureToCelsius(_ value: Double, unit: String) -> Double {
        unit.uppercased() == "F" ? (value - 32) * 5 / 9 : value
    }

    static func hiveTemperatureToCelsius(_ value: Double, unit: String) -> Double {
        temperatureToCelsius(value, unit: unit)
    }

    static func celsiusToHiveTemperature(_ celsius: Double, unit: String) -> Double {
        unit.uppercased() == "F" ? celsius * 9 / 5 + 32 : celsius
    }

    private static func roundTemperature(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func displayName(product: JSONValue, linkedDevice: JSONValue?) -> String {
        let deviceName = linkedDevice?["state"]?["name"]?.stringValue
        if deviceName == "Receiver" { return "Heating" }
        return product["state"]?["name"]?.stringValue ?? deviceName ?? product["id"]?.stringValue ?? "Hive device"
    }

    private static func uniqueCapabilities(_ capabilities: [Capability]) -> [Capability] {
        var seen: Set<CapabilityKind> = []
        return capabilities.filter { seen.insert($0.kind).inserted }
    }
}
