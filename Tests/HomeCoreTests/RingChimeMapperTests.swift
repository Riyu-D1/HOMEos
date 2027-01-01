import Foundation
import Testing
@testable import HomeCore

/// Ring Chime Pro is mapped as a truthful status accessory. HOMEos reports
/// whether Ring says the chime is online but never invents chime, volume or
/// Wi-Fi-extender controls the integration does not implement.
struct RingChimeMapperTests {
    private func mapped(_ json: String) throws -> [Device] {
        let response = try JSONValue.decode(string: json)
        return RingDeviceMapper.devices(from: response, integrationID: "ring.test")
    }

    @Test func chimeMapsAsConnectivityOnlyStatusAccessory() throws {
        let devices = try mapped("""
        {"chimes":[{
            "id": 7001001,
            "description": "Hall Chime Pro",
            "kind": "chime_pro",
            "firmware_version": "1.2.3",
            "alerts": {"connection": "online"}
        }]}
        """)
        let chime = try #require(devices.first)

        #expect(chime.id == DeviceID(integrationID: "ring.test", nativeID: "7001001"))
        #expect(chime.name == "Hall Chime Pro")
        #expect(chime.model == "chime_pro")
        #expect(chime.connectivity == .online)
        #expect(chime.state[.online]?.boolValue == true)
        #expect(chime.state.isReachable)

        // Status only: no camera, light, siren, power or chime control.
        #expect(chime.capabilities.count == 1)
        #expect(chime.supports(.connectivity))
        #expect(!chime.supports(.camera))
        #expect(!chime.supports(.motionEvents))
        #expect(!chime.supports(.dingEvents))
        #expect(!chime.supports(.power))
        #expect(!chime.supports(.cameraLight))
        #expect(!chime.supports(.siren))
        #expect(!chime.supports(.battery))

        #expect(chime.metadata["ring.chime"] == "true")
        #expect(chime.metadata["ring.accessoryOnly"] == "true")
        #expect(chime.metadata["ring.kind"] == "chime_pro")
        #expect(chime.metadata["ring.connection"] == "online")
        #expect(chime.metadata["ring.doorbot"] == "false")
    }

    @Test func offlineChimeIsReportedDisconnectedRatherThanUnsupported() throws {
        let devices = try mapped("""
        {"chimes":[{
            "id": 7001002,
            "description": "Garden Chime",
            "kind": "chime",
            "alerts": {"connection": "offline"}
        }]}
        """)
        let chime = try #require(devices.first)

        #expect(chime.connectivity == .offline)
        #expect(chime.state[.online]?.boolValue == false)
        #expect(!chime.state.isReachable)
        #expect(chime.metadata["ring.chime"] == "true")
        #expect(chime.metadata["ring.connection"] == "offline")
        #expect(chime.supports(.connectivity))
    }

    @Test func chimeFallsBackToStatusFieldWhenAlertsConnectionIsAbsent() throws {
        // Some account payloads report the chime state under `status` rather
        // than `alerts.connection`.
        let devices = try mapped("""
        {"chimes":[{
            "id": 7001003,
            "description": "Landing Chime",
            "kind": "chime_pro",
            "status": "online"
        }]}
        """)
        let chime = try #require(devices.first)

        #expect(chime.connectivity == .online)
        #expect(chime.metadata["ring.connection"] == "online")
        #expect(chime.state[.online]?.boolValue == true)
    }

    @Test func chimeWithoutDescriptionGetsAReadableFallbackName() throws {
        let devices = try mapped("""
        {"chimes":[{"id": 7001004, "kind": "chime"}]}
        """)
        let chime = try #require(devices.first)

        #expect(chime.name == "Ring Chime 7001004")
        #expect(chime.connectivity == .online)
        #expect(chime.metadata["ring.kind"] == "chime")
    }

    @Test func chimeMissingNumericIdentifierIsSkippedRatherThanGuessed() throws {
        let devices = try mapped("""
        {"chimes":[{"description": "No id", "kind": "chime"}]}
        """)
        #expect(devices.isEmpty)
    }

    @Test func stringIdentifiersMapLikeNumericIdentifiers() throws {
        let devices = try mapped("""
        {"chimes":[{"id": "7001005", "description": "String ID Chime", "alerts": {"connection": "online"}}]}
        """)
        let chime = try #require(devices.first)
        #expect(chime.id == DeviceID(integrationID: "ring.test", nativeID: "7001005"))
    }

    @Test func chimesAreMappedAlongsideCamerasAndSortedByDeviceID() throws {
        let devices = try mapped("""
        {
            "doorbots":[{"id": 48291001, "description": "Front Door", "kind": "cocoa_doorbell", "alerts": {"connection": "online", "battery": "ok"}}],
            "chimes":[{"id": 7001001, "description": "Hall Chime Pro", "kind": "chime_pro", "alerts": {"connection": "online"}}]
        }
        """)
        #expect(devices.count == 2)
        #expect(devices.map(\.id.rawValue) == devices.map(\.id.rawValue).sorted())
        let chime = try #require(devices.first { $0.metadata["ring.chime"] == "true" })
        let camera = try #require(devices.first { $0.metadata["ring.chime"] == nil })
        #expect(chime.id.rawValue == "ring.test:7001001")
        #expect(camera.id.rawValue == "ring.test:48291001")
    }
}
