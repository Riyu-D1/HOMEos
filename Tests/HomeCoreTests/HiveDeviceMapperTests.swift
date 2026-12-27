import Foundation
import Testing
@testable import HomeCore

struct HiveDeviceMapperTests {
    @Test func fixtureMapsHeatingHotwaterLightsPlugAndSensors() throws {
        let response = try json(Self.fixture)
        let mapped = HiveDeviceMapper.devices(from: response, integrationID: "hive-test")
        #expect(mapped.count == 6)
        let byNativeID = Dictionary(uniqueKeysWithValues: mapped.map { ($0.device.nativeID, $0.device) })

        let heating = try #require(byNativeID["heating-synthetic-1"])
        #expect(heating.supports(.thermostat))
        #expect(heating.supports(.heatingBoost))
        if case .heatingBoost(let boost) = heating.capabilities.first(where: {
            if case .heatingBoost = $0 { return true }
            return false
        }) {
            #expect(boost.maximumMinutes == 360)
        } else {
            Issue.record("heating boost capability missing")
        }
        #expect(heating.supports(.heatOnDemand))
        #expect(heating.supports(.battery))
        #expect(heating.state[.temperatureCelsius]?.doubleValue == 20.3)
        #expect(heating.state[.targetTemperatureCelsius]?.doubleValue == 22)
        #expect(heating.state[.thermostatMode]?.stringValue == ThermostatMode.manual.rawValue)
        #expect(heating.state[.heatingAction]?.stringValue == HeatingAction.heating.rawValue)
        #expect(heating.state[.boostRemainingMinutes]?.intValue == 8)
        #expect(heating.state[.heatOnDemandEnabled]?.boolValue == false)
        #expect(heating.state[.batteryPercent]?.intValue == 85)
        #expect(heating.metadata["hive.deviceID"] == "thermostat-synthetic-1")

        let hotWater = try #require(byNativeID["hotwater-synthetic-1"])
        #expect(hotWater.supports(.hotWater))
        #expect(hotWater.state[.hotWaterMode]?.stringValue == HotWaterMode.schedule.rawValue)

        let warmLight = try #require(byNativeID["light-warm-synthetic-1"])
        #expect(warmLight.supports(.power))
        #expect(warmLight.supports(.brightness))
        #expect(!warmLight.supports(.colorTemperature))
        #expect(warmLight.state[.brightnessPercent]?.intValue == 40)

        let colourLight = try #require(byNativeID["light-colour-synthetic-1"])
        #expect(colourLight.supports(.colorTemperature))
        #expect(colourLight.supports(.colorHSV))
        #expect(colourLight.state[.colorTemperatureKelvin] == nil)
        #expect(colourLight.state[.hueDegrees]?.intValue == 12)
        #expect(colourLight.state[.saturationPercent]?.intValue == 80)

        let plug = try #require(byNativeID["plug-synthetic-1"])
        #expect(plug.supports(.power))
        #expect(plug.supports(.energyMetering))
        #expect(plug.state[.energyWatts]?.doubleValue == 12.5)

        let contact = try #require(byNativeID["contact-synthetic-1"])
        #expect(contact.supports(.contactSensor))
        #expect(contact.state[.contactOpen]?.boolValue == true)
    }


    @Test func pyhiveAnonymizedNodesAllFixtureMapsRealPayloadShapes() throws {
        let url = try #require(Bundle.module.url(forResource: "nodes-all-pyhive-1-0-10-anonymized", withExtension: "json", subdirectory: "Fixtures/hive"))
        let data = try Data(contentsOf: url)
        let response = try JSONValue.decode(data: data)
        let mapped = HiveDeviceMapper.devices(from: response, integrationID: "hive-test")

        #expect(mapped.count == 16)
        #expect(mapped.filter { $0.productType == "heating" }.count == 1)
        #expect(mapped.filter { $0.productType == "trvcontrol" }.count == 1)
        #expect(mapped.filter { $0.productType == "hotwater" }.count == 1)
        #expect(mapped.filter { $0.productType == "activeplug" }.count == 3)
        #expect(mapped.filter { $0.productType == "warmwhitelight" }.count == 3)
        #expect(mapped.filter { $0.productType == "tuneablelight" }.count == 2)
        #expect(mapped.filter { $0.productType == "colourtuneablelight" }.count == 1)
        #expect(mapped.filter { $0.productType == "motionsensor" }.count == 1)
        #expect(mapped.filter { $0.productType == "contactsensor" }.count == 3)
        #expect(!mapped.contains { $0.productType == "hivecamera" || $0.productType == "nathermostat" || $0.productType == "sense" })

        let heating = try #require(mapped.first { $0.productType == "heating" }?.device)
        #expect(heating.name == "Heating")
        #expect(heating.state[.temperatureCelsius]?.doubleValue == 20.3)
        #expect(heating.state[.targetTemperatureCelsius]?.doubleValue == 22)
        #expect(heating.state[.boostRemainingMinutes]?.intValue == 8)
        #expect(heating.supports(.heatOnDemand))
        #expect(heating.state[.heatOnDemandEnabled]?.boolValue == false)
        #expect(heating.metadata["hive.deviceID"] == "thermostat-0000-0000-0000-000000000001")

        let trv = try #require(mapped.first { $0.productType == "trvcontrol" }?.device)
        #expect(trv.state[.thermostatMode]?.stringValue == ThermostatMode.off.rawValue)
        #expect(!trv.supports(.heatOnDemand))
        #expect(trv.metadata["hive.deviceID"] == "trv-0000-0000-0000-000000000001")

        let motion = try #require(mapped.first { $0.productType == "motionsensor" }?.device)
        #expect(motion.supports(.motionSensor))
        #expect(!motion.supports(.motionEvents))
        #expect(motion.state[.motionDetected]?.boolValue == false)

        let offlineContact = try #require(mapped.first { $0.device.nativeID == "contact-sensor-0000-0000-000000000003" }?.device)
        #expect(offlineContact.connectivity == .offline)
        #expect(offlineContact.state.isReachable == false)

        let tuneable = try #require(mapped.first { $0.device.nativeID == "light-0000-0000-0000-000000000001" }?.device)
        let colourTemperatureCapability = try #require(tuneable.capabilities.first { $0.kind == .colorTemperature })
        guard case .colorTemperature(let range) = colourTemperatureCapability else {
            Issue.record("Expected a colour-temperature capability")
            return
        }
        #expect(range.minimumKelvin == 2700)
        #expect(range.maximumKelvin == 6535)
    }

    @Test func fahrenheitAccountValuesAreStoredAsCanonicalCelsius() throws {
        var response = try json(Self.fixture)
        guard var object = response.objectValue,
              var user = object["user"]?.objectValue,
              var products = object["products"]?.arrayValue,
              var heating = products.first?.objectValue,
              var props = heating["props"]?.objectValue else {
            Issue.record("Fixture shape was not mutable as expected")
            return
        }
        user["temperatureUnit"] = .string("F")
        props["temperature"] = .number(68)
        props["minHeat"] = .number(41)
        props["maxHeat"] = .number(89.6)
        heating["props"] = .object(props)
        products[0] = .object(heating)
        object["user"] = .object(user)
        object["products"] = .array(products)
        response = .object(object)

        let mapped = HiveDeviceMapper.devices(from: response, integrationID: "hive-test")
        let heatingDevice = try #require(mapped.first { $0.device.nativeID == "heating-synthetic-1" }?.device)
        #expect(heatingDevice.state[.temperatureCelsius]?.doubleValue == 20)
        #expect(HiveDeviceMapper.celsiusToHiveTemperature(20, unit: "F") == 68)
        let capability = try #require(heatingDevice.capabilities.first { $0.kind == .thermostat })
        guard case .thermostat(let thermostat) = capability else {
            Issue.record("Expected a thermostat capability")
            return
        }
        #expect(thermostat.minimumCelsius == 5)
        #expect(thermostat.maximumCelsius == 32)
    }

    @Test func sirenHardwareIsNotMisrepresentedAsAWarmWhiteLight() throws {
        var response = try json(Self.fixture)
        guard var object = response.objectValue,
              var products = object["products"]?.arrayValue else {
            Issue.record("Fixture shape was not mutable as expected")
            return
        }
        products.append(.object([
            "id": .string("siren-synthetic-1"),
            "type": .string("warmwhitelight"),
            "parent": .string("hub-synthetic"),
            "props": .object(["online": .bool(true), "model": .string("SIREN001")]),
            "state": .object(["name": .string("Siren"), "status": .string("OFF")])
        ]))
        object["products"] = .array(products)
        response = .object(object)

        let mapped = HiveDeviceMapper.devices(from: response, integrationID: "hive-test")
        #expect(mapped.count == 6)
        #expect(!mapped.contains { $0.device.nativeID == "siren-synthetic-1" })
    }

    /// Regression: the owner's live thermostat reports `state.autoBoost` = "ENABLED"
    /// while `props.autoBoost.active` is false whenever no heat-on-demand boost is
    /// firing. The enabled setting must follow `state.autoBoost`; reading `active`
    /// instead falsely reports the feature as switched off.
    @Test func heatOnDemandEnabledFollowsStateSettingNotFiringStatus() throws {
        let response = try json(#"""
        {
          "user": {"temperatureUnit":"C"},
          "products": [
            {
              "id":"heating-live-shape","type":"heating","parent":"boiler-zone-1",
              "props":{"online":true,"temperature":19.5,"working":false,"capabilities":["BOOST"],"autoBoost":{"active":false,"duration":30,"trvs":[]},"model":"SLR1"},
              "state":{"name":"Heating","mode":"MANUAL","target":21,"autoBoost":"ENABLED"}
            }
          ],
          "devices": []
        }
        """#)
        let mapped = HiveDeviceMapper.devices(from: response, integrationID: "hive-test")
        let heating = try #require(mapped.first?.device)
        #expect(heating.supports(.heatOnDemand))
        #expect(heating.state[.heatOnDemandEnabled]?.boolValue == true)
    }

    @Test func heatOnDemandEnabledFallsBackToActiveWhenStateOmitsSetting() throws {
        let response = try json(#"""
        {
          "user": {"temperatureUnit":"C"},
          "products": [
            {
              "id":"heating-no-state-echo","type":"heating","parent":"boiler-zone-1",
              "props":{"online":true,"temperature":19.5,"working":false,"capabilities":["BOOST"],"autoBoost":{"active":true,"duration":30,"trvs":[]},"model":"SLR1"},
              "state":{"name":"Heating","mode":"MANUAL","target":21}
            }
          ],
          "devices": []
        }
        """#)
        let mapped = HiveDeviceMapper.devices(from: response, integrationID: "hive-test")
        let heating = try #require(mapped.first?.device)
        #expect(heating.state[.heatOnDemandEnabled]?.boolValue == true)
    }

    private func json(_ string: String) throws -> JSONValue {
        try JSONValue.decode(string: string)
    }

    static let fixture = #"""
    {
      "user": {"id":"user-synthetic","temperatureUnit":"C","timezone":"Europe/London"},
      "products": [
        {
          "id":"heating-synthetic-1","type":"heating","parent":"boiler-zone-1",
          "props":{"online":true,"zone":"zone-synthetic-1","temperature":20.25,"working":true,"capabilities":["BOOST"],"previous":{"mode":"SCHEDULE","target":19.5},"autoBoost":{"active":false,"target":21,"duration":30,"trvs":["trv-synthetic-1"]},"model":"SLR1","version":"09000000"},
          "state":{"name":"Heating","mode":"BOOST","boost":8,"target":22,"frostProtection":7,"schedule":{}}
        },
        {
          "id":"hotwater-synthetic-1","type":"hotwater","parent":"boiler-zone-1",
          "props":{"online":true,"zone":"zone-synthetic-1","capabilities":["BOOST"],"previous":{"mode":"OFF"},"model":"SLR2","version":"08000000"},
          "state":{"name":"Hotwater","mode":"SCHEDULE","schedule":{}}
        },
        {
          "id":"light-warm-synthetic-1","type":"warmwhitelight","parent":"hub-synthetic",
          "props":{"online":true,"model":"FWBulb01","version":"10000000","manufacturer":"SyntheticLux"},
          "state":{"name":"Warm Lamp","status":"ON","brightness":40,"mode":"MANUAL"}
        },
        {
          "id":"light-colour-synthetic-1","type":"colourtuneablelight","parent":"hub-synthetic",
          "props":{"online":true,"model":"RGBBulb01UK","version":"11200002","manufacturer":"SyntheticLux","colourTemperature":{"min":2700,"max":6535}},
          "state":{"name":"Colour Lamp","status":"ON","brightness":75,"colourMode":"COLOUR","colourTemperature":2703,"hue":12,"saturation":80,"value":100,"mode":"MANUAL"}
        },
        {
          "id":"plug-synthetic-1","type":"activeplug","parent":"hub-synthetic",
          "props":{"online":true,"model":"SLP2b","version":"01045700","manufacturer":"SyntheticPlugCo","powerConsumption":12.5},
          "state":{"name":"Plug","status":"ON","mode":"MANUAL"}
        },
        {
          "id":"contact-synthetic-1","type":"contactsensor","parent":"hub-synthetic",
          "props":{"online":true,"model":"DWS003","version":"05042603","manufacturer":"SyntheticHive","status":"OPEN","capabilities":["CONTACT_SENSOR"]},
          "state":{"name":"Door"}
        },
        {
          "id":"camera-synthetic-1","type":"hivecamera","parent":"hub-synthetic",
          "props":{"online":true},"state":{"name":"Unsupported camera"}
        }
      ],
      "devices": [
        {"id":"hub-synthetic","type":"hub","parent":"hub-synthetic","props":{"online":true,"model":"SENSE","version":"1.0","manufacturer":"SyntheticHive"},"state":{"name":"Hub"}},
        {"id":"thermostat-synthetic-1","type":"thermostatui","parent":"boiler-zone-1","props":{"online":true,"zone":"zone-synthetic-1","battery":85,"signal":75,"model":"SLT3","version":"01000000","manufacturer":"SyntheticHive"},"state":{"name":"Thermostat"}},
        {"id":"light-warm-synthetic-1","type":"warmwhitelight","parent":"hub-synthetic","props":{"online":true,"model":"FWBulb01","version":"10000000","manufacturer":"SyntheticLux"},"state":{"name":"Warm Lamp"}},
        {"id":"light-colour-synthetic-1","type":"colourtuneablelight","parent":"hub-synthetic","props":{"online":true,"model":"RGBBulb01UK","version":"11200002","manufacturer":"SyntheticLux"},"state":{"name":"Colour Lamp"}},
        {"id":"plug-synthetic-1","type":"activeplug","parent":"hub-synthetic","props":{"online":true,"model":"SLP2b","version":"01045700","manufacturer":"SyntheticPlugCo"},"state":{"name":"Plug"}},
        {"id":"contact-synthetic-1","type":"contactsensor","parent":"hub-synthetic","props":{"online":true,"model":"DWS003","version":"05042603","manufacturer":"SyntheticHive","battery":95,"signal":98},"state":{"name":"Door"}}
      ],
      "actions": []
    }
    """#
}
