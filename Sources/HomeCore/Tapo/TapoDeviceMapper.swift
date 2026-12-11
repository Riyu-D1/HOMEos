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
}

enum TapoDeviceMapper {
    static let controllableDeviceTypes: Set<String> = [
        "SMART.TAPOPLUG",
        "SMART.TAPOBULB",
        "SMART.TAPOSWITCH",
        "SMART.KASAPLUG",
        "SMART.KASASWITCH"
    ]

    static func isSupportedControllableDevice(_ deviceType: String) -> Bool {
        controllableDeviceTypes.contains(deviceType)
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

    static func device(from snapshot: TapoDeviceSnapshot) throws -> Device {
        guard let nativeID = nativeID(from: snapshot.info, endpoint: snapshot.endpoint), !nativeID.isEmpty else {
            throw TapoTransportError.invalidResponse("Tapo device did not report a stable device_id")
        }
        let info = snapshot.info
        let type = info["type"]?.stringValue ?? snapshot.endpoint.deviceType
        var capabilities: [Capability] = [.power(PowerCapability()), .connectivity(ConnectivityCapability())]
        if snapshot.components["brightness"] != nil, info["brightness"] != nil {
            capabilities.append(.brightness(BrightnessCapability(minimumPercent: 0, maximumPercent: 100)))
        }
        if snapshot.components["color"] != nil, info["hue"] != nil, info["saturation"] != nil {
            capabilities.append(.colorHSV(ColorHSVCapability()))
        }
        if snapshot.components["color_temperature"] != nil {
            let range = colorTemperatureRange(from: info)
            if range.minimum != range.maximum {
                capabilities.append(.colorTemperature(ColorTemperatureCapability(minimumKelvin: range.minimum, maximumKelvin: range.maximum)))
            }
        }
        if snapshot.components["light_effect"] != nil, let effectIDs = effectIDs(from: snapshot.lightEffectRules), !effectIDs.isEmpty {
            capabilities.append(.lightEffect(LightEffectCapability(effectIDs: effectIDs)))
        }
        if snapshot.components["energy_monitoring"] != nil {
            capabilities.append(.energyMetering(EnergyMeteringCapability(measurementKeys: ["currentPowerWatts", "todayEnergyKWh", "monthEnergyKWh"])))
        }

        var values: [StateKey: StateValue] = [
            .power: .bool(info["device_on"]?.boolValue ?? false),
            .online: .bool(true)
        ]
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

        var metadata: [String: String] = [
            "host": snapshot.endpoint.host,
            "tapo.deviceType": type,
            "tapo.components": snapshot.components.keys.sorted().joined(separator: ",")
        ]
        if let encryption = snapshot.endpoint.encryptionType {
            metadata["tapo.encryption"] = encryption.rawValue
        }
        metadata["tapo.loginVersion"] = String(snapshot.endpoint.loginVersion)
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
            state: DeviceState(values: values, updatedAt: Date(), isReachable: true, isStale: false, source: "tapo.local"),
            connectivity: .online,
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
