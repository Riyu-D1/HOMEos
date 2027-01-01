import Foundation

struct TapoDeviceSnapshot: Sendable {
    var integrationID: IntegrationID
    var endpoint: TapoDiscoveredDevice
    var info: JSONValue
    var components: [String: Int]
    var lightEffectRules: JSONValue? = nil
    var energyUsage: JSONValue? = nil
    var currentPower: JSONValue? = nil
    var emeterData: JSONValue? = nil
    var parentNativeID: String? = nil
}

enum TapoDeviceMapper {
    static let controllableDeviceTypes: Set<String> = [
        "SMART.TAPOPLUG",
        "SMART.TAPOBULB",
        "SMART.TAPOSWITCH",
        "SMART.KASAPLUG",
        "SMART.KASASWITCH"
    ]

    static let supportedParentDeviceTypes: Set<String> = controllableDeviceTypes.union([
        "SMART.TAPOHUB"
    ])

    static func isSupportedParentDevice(_ deviceType: String) -> Bool {
        supportedParentDeviceTypes.contains(deviceType)
    }

    static func components(from componentNegotiation: JSONValue?) -> [String: Int] {
        guard let list = componentNegotiation?["component_list"]?.arrayValue else { return [:] }
        var components: [String: Int] = [:]
        for item in list {
            guard let id = item["id"]?.stringValue else { continue }
            components[id] = item["ver_code"]?.intValue ?? 1
        }
        return components
    }

    static func nativeID(from info: JSONValue, endpoint: TapoDiscoveredDevice) -> String? {
        info["device_id"]?.stringValue ?? endpoint.deviceID ?? endpoint.mac?.replacingOccurrences(of: "-", with: "").lowercased()
    }

    /// A device of a type HOMEos does not control yet, built only from what
    /// UDP discovery reported. It carries no capabilities, so no control is
    /// offered; the shell shows it honestly as unsupported.
    static func unsupportedDevice(endpoint: TapoDiscoveredDevice, integrationID: IntegrationID) -> Device? {
        guard let nativeID = nativeID(from: .null, endpoint: endpoint), !nativeID.isEmpty else { return nil }
        return Device(
            id: DeviceID(integrationID: integrationID, nativeID: nativeID),
            integrationID: integrationID,
            nativeID: nativeID,
            name: endpoint.deviceModel ?? endpoint.deviceType,
            manufacturer: "TP-Link",
            model: endpoint.deviceModel,
            capabilities: [],
            state: DeviceState(values: [:], updatedAt: Date(), isReachable: true, isStale: false, source: "tapo.discovery"),
            connectivity: .online,
            metadata: [
                "host": endpoint.host,
                "tapo.deviceType": endpoint.deviceType,
                Device.unsupportedReasonKey: "HOMEos does not support \(endpoint.deviceType) devices yet."
            ]
        )
    }

    static func device(from snapshot: TapoDeviceSnapshot) throws -> Device {
        guard let nativeID = nativeID(from: snapshot.info, endpoint: snapshot.endpoint), !nativeID.isEmpty else {
            throw TapoTransportError.invalidResponse("Tapo device did not report a stable device_id")
        }
        let info = snapshot.info
        let type = info["type"]?.stringValue ?? snapshot.endpoint.deviceType
        let category = info["category"]?.stringValue
        let temperatureUnit = info["temp_unit"]?.stringValue
        var capabilities: [Capability] = [.connectivity(ConnectivityCapability())]
        var metadata: [String: String] = [
            "host": snapshot.endpoint.host,
            "tapo.deviceType": type,
            "tapo.components": snapshot.components.keys.sorted().joined(separator: ",")
        ]
        if info["device_on"]?.boolValue != nil {
            capabilities.insert(.power(PowerCapability()), at: 0)
        }
        if snapshot.components["brightness"] != nil, info["brightness"] != nil {
            capabilities.append(.brightness(BrightnessCapability(minimumPercent: 0, maximumPercent: 100)))
        }
        if snapshot.components["color"] != nil, info["hue"] != nil, info["saturation"] != nil {
            capabilities.append(.colorHSV(ColorHSVCapability()))
        }
        if snapshot.components["color_temperature"] != nil {
            let range = colorTemperatureRange(from: info)
            if DeviceCapabilityBounds.isValidIncreasing(range.minimum, range.maximum) {
                capabilities.append(.colorTemperature(ColorTemperatureCapability(minimumKelvin: range.minimum, maximumKelvin: range.maximum)))
            } else {
                capabilities.append(.colorTemperature(ColorTemperatureCapability(minimumKelvin: range.minimum, maximumKelvin: range.maximum)))
                metadata["homeos.capabilityUnavailable.colorTemperature"] = "This light reported an invalid colour-temperature range."
            }
        }
        if snapshot.components["light_effect"] != nil, let effectIDs = effectIDs(from: snapshot.lightEffectRules), !effectIDs.isEmpty {
            capabilities.append(.lightEffect(LightEffectCapability(effectIDs: effectIDs)))
        }
        if snapshot.parentNativeID == nil, snapshot.components["energy_monitoring"] != nil {
            capabilities.append(.energyMetering(EnergyMeteringCapability(measurementKeys: ["currentPowerWatts", "todayEnergyKWh", "monthEnergyKWh"])))
        }

        // Device-local automation marker capabilities. Presence of the SMART
        // component is the honest signal: the rule lists themselves are read
        // on demand through the automation adapter helpers, not polled as
        // device state.
        if snapshot.components["schedule"] != nil {
            capabilities.append(.deviceSchedule(DeviceScheduleCapability()))
        }
        if snapshot.components["countdown"] != nil {
            capabilities.append(.countdownTimer(CountdownTimerCapability()))
        }
        if snapshot.components["antitheft"] != nil {
            capabilities.append(.awayMode(AwayModeCapability()))
        }

        let isThermostat = category == "subg.trv" || snapshot.components["temp_control"] != nil
        if isThermostat {
            let minimum = info["min_control_temp"]?.doubleValue.map { temperatureToCelsius($0, unit: temperatureUnit) } ?? 5
            let maximum = info["max_control_temp"]?.doubleValue.map { temperatureToCelsius($0, unit: temperatureUnit) } ?? 30
            capabilities.append(.thermostat(ThermostatCapability(minimumCelsius: minimum, maximumCelsius: maximum, modes: [.heat, .off])))
            if !DeviceCapabilityBounds.isValidIncreasing(minimum, maximum) {
                metadata["homeos.capabilityUnavailable.thermostat"] = "This thermostat reported an invalid temperature range."
            }
        } else if category == "subg.trigger.temp-hmdt-sensor" || snapshot.components["temperature"] != nil {
            if info["current_temp"]?.doubleValue != nil {
                capabilities.append(.temperatureSensor(TemperatureSensorCapability()))
            }
        }
        if category == "subg.trigger.temp-hmdt-sensor" || snapshot.components["humidity"] != nil {
            if info["current_humidity"]?.doubleValue != nil {
                capabilities.append(.humiditySensor(HumiditySensorCapability()))
            }
        }
        if category == "subg.trigger.motion-sensor", info["detected"]?.boolValue != nil {
            capabilities.append(.motionSensor(MotionSensorCapability()))
        }
        if category == "subg.trigger.contact-sensor", info["open"]?.boolValue != nil {
            capabilities.append(.contactSensor(ContactSensorCapability()))
        }
        if snapshot.components["battery_detect"] != nil || info["battery_percentage"] != nil || info["at_low_battery"] != nil || info["is_low"] != nil {
            capabilities.append(.battery(BatteryCapability()))
        }

        let reportedOnline = info["status"]?.stringValue.map { $0 != "offline" } ?? true
        var values: [StateKey: StateValue] = [
            .online: .bool(reportedOnline)
        ]
        if let deviceOn = info["device_on"]?.boolValue {
            values[.power] = .bool(deviceOn)
        }
        if let brightness = activeEffectBrightness(info: info, rules: snapshot.lightEffectRules) ?? info["brightness"]?.intValue {
            values[.brightnessPercent] = .int(brightness)
        }
        if let hue = info["hue"]?.intValue {
            values[.hueDegrees] = .int(hue)
        }
        if let saturation = info["saturation"]?.intValue {
            values[.saturationPercent] = .int(saturation)
        }
        if let colorTemperature = info["color_temp"]?.intValue, colorTemperature > 0 {
            values[.colorTemperatureKelvin] = .int(colorTemperature)
        }
        if let rssi = info["rssi"]?.intValue {
            values[.signalStrength] = .int(rssi)
        }
        if info["dynamic_light_effect_enable"]?.boolValue == true,
           let effectID = info["dynamic_light_effect_id"]?.stringValue ?? snapshot.lightEffectRules?["current_rule_id"]?.stringValue {
            values[.lightEffectID] = .string(effectID)
        }
        if isThermostat {
            if let current = info["current_temp"]?.doubleValue {
                values[.temperatureCelsius] = .double(temperatureToCelsius(current, unit: temperatureUnit))
            }
            if let target = info["target_temp"]?.doubleValue {
                values[.targetTemperatureCelsius] = .double(temperatureToCelsius(target, unit: temperatureUnit))
            }
            let frostProtection = info["frost_protection_on"]?.boolValue == true
            values[.thermostatMode] = .string((frostProtection ? ThermostatMode.off : ThermostatMode.heat).rawValue)
            values[.heatingAction] = .string(heatingAction(info: info, frostProtection: frostProtection).rawValue)
        } else if let current = info["current_temp"]?.doubleValue,
                  category == "subg.trigger.temp-hmdt-sensor" || snapshot.components["temperature"] != nil {
            values[.temperatureCelsius] = .double(temperatureToCelsius(current, unit: temperatureUnit))
        }
        if let humidity = info["current_humidity"]?.doubleValue,
           category == "subg.trigger.temp-hmdt-sensor" || snapshot.components["humidity"] != nil {
            values[.humidityPercent] = .double(humidity)
        }
        if let detected = info["detected"]?.boolValue, category == "subg.trigger.motion-sensor" {
            values[.motionDetected] = .bool(detected)
        }
        if let open = info["open"]?.boolValue, category == "subg.trigger.contact-sensor" {
            values[.contactOpen] = .bool(open)
        }
        if let battery = info["battery_percentage"]?.intValue {
            values[.batteryPercent] = .int(battery)
        }
        if let lowBattery = info["at_low_battery"]?.boolValue ?? info["is_low"]?.boolValue {
            values[.batteryLow] = .bool(lowBattery)
        }
        if let milliwatts = snapshot.emeterData?["power_mw"]?.doubleValue {
            values[.energyWatts] = .double(milliwatts / 1000)
        } else if let milliwatts = snapshot.energyUsage?["current_power"]?.doubleValue {
            values[.energyWatts] = .double(milliwatts / 1000)
        } else if let watts = snapshot.currentPower?["current_power"]?.doubleValue {
            values[.energyWatts] = .double(watts)
        }
        if let todayWattHours = snapshot.energyUsage?["today_energy"]?.doubleValue {
            values[.todayEnergyKWh] = .double(todayWattHours / 1000)
        }
        if let monthWattHours = snapshot.energyUsage?["month_energy"]?.doubleValue {
            values[.monthEnergyKWh] = .double(monthWattHours / 1000)
        }

        if let encryption = snapshot.endpoint.encryptionType {
            metadata["tapo.encryption"] = encryption.rawValue
        }
        metadata["tapo.loginVersion"] = String(snapshot.endpoint.loginVersion)
        if let parentNativeID = snapshot.parentNativeID {
            metadata["tapo.parentDeviceID"] = parentNativeID
        }
        if let category {
            metadata["tapo.category"] = category
        }
        if let temperatureUnit {
            metadata["tapo.temperatureUnit"] = temperatureUnit
        }
        if let position = info["position"]?.intValue {
            metadata["tapo.position"] = String(position)
        }
        if let slotNumber = info["slot_number"]?.intValue {
            metadata["tapo.slotNumber"] = String(slotNumber)
        }
        if let effectNames = effectNamesByID(from: snapshot.lightEffectRules) {
            for (id, name) in effectNames {
                metadata["tapo.effect.\(id)"] = name
            }
        }
        if info["overheated"]?.boolValue == true {
            metadata["tapo.overheated"] = "true"
        }

        let deviceID = DeviceID(integrationID: snapshot.integrationID, nativeID: nativeID)
        return Device(
            id: deviceID,
            integrationID: snapshot.integrationID,
            nativeID: nativeID,
            name: decodedNickname(info["nickname"]?.stringValue) ?? snapshot.endpoint.deviceModel ?? type,
            manufacturer: "TP-Link",
            model: info["model"]?.stringValue ?? snapshot.endpoint.deviceModel,
            firmwareVersion: info["fw_ver"]?.stringValue,
            hardwareVersion: info["hw_ver"]?.stringValue,
            capabilities: capabilities,
            state: DeviceState(values: values, updatedAt: Date(), isReachable: reportedOnline, isStale: false, source: "tapo.local"),
            connectivity: reportedOnline ? .online : .offline,
            metadata: metadata
        )
    }

    static func decodedNickname(_ encoded: String?) -> String? {
        guard let encoded, !encoded.isEmpty else { return nil }
        if let data = Data(base64Encoded: encoded), let decoded = String(data: data, encoding: .utf8), !decoded.isEmpty {
            return decoded
        }
        return encoded
    }

    static func colorTemperatureRange(from info: JSONValue) -> (minimum: Int, maximum: Int) {
        guard let values = info["color_temp_range"]?.arrayValue,
              values.count >= 2,
              let minimum = values[0].intValue,
              let maximum = values[1].intValue else {
            return (2500, 6500)
        }
        return (minimum, maximum)
    }

    static func temperatureToCelsius(_ value: Double, unit: String?) -> Double {
        unit?.lowercased() == "fahrenheit" ? (value - 32) * 5 / 9 : value
    }

    static func celsiusToTapoTemperature(_ celsius: Double, unit: String?) -> Double {
        unit?.lowercased() == "fahrenheit" ? celsius * 9 / 5 + 32 : celsius
    }

    static func heatingAction(info: JSONValue, frostProtection: Bool) -> HeatingAction {
        let states = Set(info["trv_states"]?.arrayValue?.compactMap(\.stringValue) ?? []).subtracting(["low_battery"])
        if frostProtection || states.contains("shutdown") { return .off }
        if states.contains("heating") { return .heating }
        if states.isEmpty || states.isSubset(of: ["progress_calibration", "hold_on"]) { return .idle }
        return .unknown
    }

    static func effectIDs(from rules: JSONValue?) -> [String]? {
        guard let list = rules?["rule_list"]?.arrayValue else { return nil }
        return list.compactMap { $0["id"]?.stringValue }.sorted()
    }

    static func effectRule(id: String, from rules: JSONValue?) -> JSONValue? {
        rules?["rule_list"]?.arrayValue?.first { $0["id"]?.stringValue == id }
    }

    static func effectBrightness(id: String, from rules: JSONValue?) -> Int? {
        effectRule(id: id, from: rules)?["color_status_list"]?.arrayValue?.first?.arrayValue?.first?.intValue
    }

    static func activeEffectBrightness(info: JSONValue, rules: JSONValue?) -> Int? {
        guard info["dynamic_light_effect_enable"]?.boolValue == true else { return nil }
        guard let effectID = info["dynamic_light_effect_id"]?.stringValue ?? rules?["current_rule_id"]?.stringValue else { return nil }
        return effectBrightness(id: effectID, from: rules)
    }

    static func effectNamesByID(from rules: JSONValue?) -> [String: String]? {
        guard let list = rules?["rule_list"]?.arrayValue else { return nil }
        let defaults = ["L1": "Party", "L2": "Relax"]
        var result: [String: String] = [:]
        for item in list {
            guard let id = item["id"]?.stringValue else { continue }
            if let encoded = item["scene_name"]?.stringValue, !encoded.isEmpty {
                result[id] = decodedNickname(encoded) ?? encoded
            } else {
                result[id] = defaults[id] ?? id
            }
        }
        return result
    }
}
