import Foundation
import Testing
@testable import HomeCore

struct TapoDeviceMapperTests {
    private func json(_ string: String) throws -> JSONValue {
        try JSONValue.decode(string: string)
    }

    private func endpoint() -> TapoDiscoveredDevice {
        TapoDiscoveredDevice(
            host: "192.0.2.20",
            discoveryPort: 20002,
            deviceType: "SMART.TAPOBULB",
            deviceModel: "L530",
            deviceID: "synthetic-device-id",
            mac: "AA-BB-CC-DD-EE-FF",
            encryptionType: .klap,
            loginVersion: 2,
            supportsHTTPS: false,
            httpPort: 80
        )
    }

    @Test func smartBulbMapsOnlyEvidenceBackedCapabilitiesAndState() throws {
        let info = try json(#"""
        {
          "device_id": "synthetic-device-id",
          "type": "SMART.TAPOBULB",
          "model": "L530",
          "nickname": "VGVzdCBMaXZpbmcgUm9vbQ==",
          "fw_ver": "fixture-fw",
          "hw_ver": "fixture-hw",
          "device_on": true,
          "brightness": 73,
          "hue": 210,
          "saturation": 44,
          "color_temp": 3000,
          "color_temp_range": [2500, 6500],
          "rssi": -61,
          "dynamic_light_effect_enable": false
        }
        """#)
        let components: [String: Int] = [
            "device": 1,
            "brightness": 1,
            "color": 1,
            "color_temperature": 1,
            "light_effect": 1
        ]
        let effects = try json(#"""
        {"rule_list":[
          {"id":"L1","scene_name":"","enable":false},
          {"id":"FX2","scene_name":"U3ludGhldGlj","enable":false}
        ]}
        """#)
        let snapshot = TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: components,
            lightEffectRules: effects,
            energyUsage: nil
        )
        let device = try TapoDeviceMapper.device(from: snapshot)

        #expect(device.id.rawValue == "tapo-test:synthetic-device-id")
        #expect(device.name == "Test Living Room")
        #expect(device.supports(.power))
        #expect(device.supports(.brightness))
        #expect(device.supports(.colorHSV))
        #expect(device.supports(.colorTemperature))
        #expect(device.supports(.lightEffect))
        #expect(!device.supports(.energyMetering))
        #expect(device.state[.power]?.boolValue == true)
        #expect(device.state[.brightnessPercent]?.intValue == 73)
        #expect(device.state[.hueDegrees]?.intValue == 210)
        #expect(device.state[.saturationPercent]?.intValue == 44)
        #expect(device.state[.colorTemperatureKelvin]?.intValue == 3000)
        #expect(device.state[.signalStrength]?.intValue == -61)
        #expect(device.metadata["tapo.effect.L1"] == "Party")
        #expect(device.metadata["tapo.effect.FX2"] == "Synthetic")
    }

    @Test func activeLightEffectBrightnessOverridesPlainBrightnessState() throws {
        let info = try json(#"""
        {
          "device_id":"synthetic-device-id",
          "type":"SMART.TAPOBULB",
          "model":"L530",
          "device_on":true,
          "brightness":73,
          "dynamic_light_effect_enable":true,
          "dynamic_light_effect_id":"L1"
        }
        """#)
        let effects = try json(#"""
        {
          "current_rule_id":"L1",
          "rule_list":[{"id":"L1","scene_name":"","enable":true,"color_status_list":[[33,0,0,2700],[33,321,99,0]]}]
        }
        """#)
        let device = try TapoDeviceMapper.device(from: TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: ["device": 1, "brightness": 1, "light_effect": 1],
            lightEffectRules: effects
        ))

        #expect(device.state[.brightnessPercent]?.intValue == 33)
        #expect(device.state[.lightEffectID]?.stringValue == "L1")
    }

    @Test func plugEnergyUsageUsesMilliwattToWattConversion() throws {
        let info = try json(#"""
        {
          "device_id":"synthetic-plug-id",
          "type":"SMART.TAPOPLUG",
          "model":"P110",
          "nickname":"VGVzdCBQbHVn",
          "device_on":true,
          "rssi":-40
        }
        """#)
        let energy = try json(#"""
        {"current_power":15340,"today_energy":120,"month_energy":2400}
        """#)
        let snapshot = TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: ["device": 1, "energy_monitoring": 1],
            lightEffectRules: nil,
            energyUsage: energy
        )
        let device = try TapoDeviceMapper.device(from: snapshot)

        #expect(device.supports(.energyMetering))
        #expect(device.state[.energyWatts]?.doubleValue == 15.34)
        #expect(device.state[.todayEnergyKWh]?.doubleValue == 0.12)
        #expect(device.state[.monthEnergyKWh]?.doubleValue == 2.4)
        #expect(!device.supports(.brightness))
        #expect(!device.supports(.colorHSV))
    }

    @Test func emeterDataTakesPriorityAndCurrentPowerFallbackUsesWatts() throws {
        let info = try json(#"""
        {"device_id":"synthetic-plug-id","type":"SMART.TAPOPLUG","nickname":"VGVzdA==","device_on":true}
        """#)
        let energy = try json(#"{"current_power":9000}"#)
        let currentPower = try json(#"{"current_power":7.5}"#)
        let emeter = try json(#"{"power_mw":12300}"#)
        let withEmeter = try TapoDeviceMapper.device(from: TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: ["energy_monitoring": 2],
            energyUsage: energy,
            currentPower: currentPower,
            emeterData: emeter
        ))
        #expect(withEmeter.state[.energyWatts]?.doubleValue == 12.3)

        let withFallback = try TapoDeviceMapper.device(from: TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: ["energy_monitoring": 2],
            energyUsage: nil,
            currentPower: currentPower,
            emeterData: nil
        ))
        #expect(withFallback.state[.energyWatts]?.doubleValue == 7.5)
    }

    @Test func degenerateColorTemperatureRangeDoesNotExposeWritableCapability() throws {
        let info = try json(#"""
        {
          "device_id":"synthetic-device-id",
          "type":"SMART.TAPOBULB",
          "nickname":"VGVzdA==",
          "device_on":true,
          "color_temp":2700,
          "color_temp_range":[2700,2700]
        }
        """#)
        let snapshot = TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: ["device": 1, "color_temperature": 1],
            lightEffectRules: nil,
            energyUsage: nil
        )
        let device = try TapoDeviceMapper.device(from: snapshot)
        #expect(!device.supports(.colorTemperature))
    }

    @Test func missingReportedColorTemperatureRangeUsesDocumentedProtocolDefault() throws {
        let info = try json(#"""
        {
          "device_id":"synthetic-device-id",
          "type":"SMART.TAPOBULB",
          "nickname":"VGVzdA==",
          "device_on":true,
          "color_temp":2700
        }
        """#)
        let snapshot = TapoDeviceSnapshot(
            integrationID: "tapo-test",
            endpoint: endpoint(),
            info: info,
            components: ["device": 1, "color_temperature": 1],
            lightEffectRules: nil,
            energyUsage: nil
        )
        let device = try TapoDeviceMapper.device(from: snapshot)
        guard case .colorTemperature(let capability)? = device.capability(.colorTemperature) else {
            Issue.record("Expected colour temperature capability")
            return
        }
        #expect(capability.minimumKelvin == 2500)
        #expect(capability.maximumKelvin == 6500)
    }
}
