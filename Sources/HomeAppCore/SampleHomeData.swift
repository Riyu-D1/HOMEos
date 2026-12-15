import Foundation
import HomeCore

/// Deterministic app-owned sample data for future UI tests, previews and screenshots.
///
/// These are plain HomeCore values, not a fake backend integration. IDs use the
/// `sample.` namespace and every device carries `homeos.sample = true` metadata.
/// Capabilities are conservative and truthful: the doorbell does not claim Ring live
/// view, unsupported devices do not invent controls, and offline/stale devices keep
/// their last-known state distinct from current confirmed state.
public enum SampleHomeData {
    public static let referenceDate = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 00:00:00 UTC

    public static let tapoIntegrationID: IntegrationID = "sample.tapo"
    public static let hiveIntegrationID: IntegrationID = "sample.hive"
    public static let ringIntegrationID: IntegrationID = "sample.ring"

    private static let sampleMetadata = ["homeos.sample": "true"]

    public static let home = Home(
        id: "sample.home",
        name: "Sample Home",
        createdAt: referenceDate,
        updatedAt: referenceDate
    )

    public static let rooms: [Room] = [
        Room(id: "sample.room.kitchen", homeID: home.id, name: "Kitchen", sortOrder: 0),
        Room(id: "sample.room.bedroom", homeID: home.id, name: "Bedroom", sortOrder: 1),
        Room(id: "sample.room.hall", homeID: home.id, name: "Hall", sortOrder: 2),
        Room(id: "sample.room.office", homeID: home.id, name: "Office", sortOrder: 3),
        Room(id: "sample.room.outside", homeID: home.id, name: "Outside", sortOrder: 4)
    ]

    public static let kitchenLampOn = Device(
        id: "sample.tapo:kitchen-lamp",
        integrationID: tapoIntegrationID,
        nativeID: "kitchen-lamp",
        roomID: RoomID(rawValue: "sample.room.kitchen"),
        name: "Kitchen Lamp",
        manufacturer: "Sample",
        model: "Dimmable Lamp",
        capabilities: [
            .power(PowerCapability()),
            .brightness(BrightnessCapability(minimumPercent: 1, maximumPercent: 100)),
            .colorTemperature(ColorTemperatureCapability(minimumKelvin: 2200, maximumKelvin: 6500))
        ],
        state: DeviceState(
            values: [
                .power: .bool(true),
                .brightnessPercent: .int(68),
                .colorTemperatureKelvin: .int(3000)
            ],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    public static let bedroomLampOff = Device(
        id: "sample.tapo:bedroom-lamp",
        integrationID: tapoIntegrationID,
        nativeID: "bedroom-lamp",
        roomID: RoomID(rawValue: "sample.room.bedroom"),
        name: "Bedroom Lamp",
        manufacturer: "Sample",
        model: "Dimmable Lamp",
        capabilities: [
            .power(PowerCapability()),
            .brightness(BrightnessCapability(minimumPercent: 1, maximumPercent: 100))
        ],
        state: DeviceState(
            values: [
                .power: .bool(false),
                .brightnessPercent: .int(35)
            ],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    public static let hallThermostat = Device(
        id: "sample.hive:hall-thermostat",
        integrationID: hiveIntegrationID,
        nativeID: "hall-thermostat",
        roomID: RoomID(rawValue: "sample.room.hall"),
        name: "Hall Thermostat",
        manufacturer: "Sample",
        model: "Heating Thermostat",
        capabilities: [
            .thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 30, modes: [.schedule, .manual, .off])),
            .temperatureSensor(TemperatureSensorCapability())
        ],
        state: DeviceState(
            values: [
                .temperatureCelsius: .double(19.5),
                .targetTemperatureCelsius: .double(21.0),
                .thermostatMode: .string(ThermostatMode.manual.rawValue),
                .heatingAction: .string(HeatingAction.heating.rawValue)
            ],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    /// Read-only deterministic hot-water fixture used to exercise the same
    /// truthful capability path as a Hive receiver. It is sample presentation
    /// data only; it is not evidence about a live Hive installation.
    public static let hallHotWater = Device(
        id: "sample.hive:hall-hot-water",
        integrationID: hiveIntegrationID,
        nativeID: "hall-hot-water",
        roomID: RoomID(rawValue: "sample.room.hall"),
        name: "Hall Hot Water",
        manufacturer: "Sample",
        model: "Hot Water Receiver",
        capabilities: [.hotWater(HotWaterCapability())],
        state: DeviceState(
            values: [.hotWaterMode: .string(HotWaterMode.schedule.rawValue)],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    public static let officePlugOffline = Device(
        id: "sample.tapo:office-plug",
        integrationID: tapoIntegrationID,
        nativeID: "office-plug",
        roomID: RoomID(rawValue: "sample.room.office"),
        name: "Office Plug",
        manufacturer: "Sample",
        model: "Smart Plug",
        capabilities: [.power(PowerCapability())],
        state: DeviceState(
            values: [.power: .bool(true)],
            updatedAt: referenceDate,
            isReachable: false,
            isStale: true,
            source: "sample"
        ),
        connectivity: .offline,
        metadata: sampleMetadata
    )

    public static let porchLightStale = Device(
        id: "sample.tapo:porch-light",
        integrationID: tapoIntegrationID,
        nativeID: "porch-light",
        roomID: RoomID(rawValue: "sample.room.outside"),
        name: "Porch Light",
        manufacturer: "Sample",
        model: "Outdoor Light",
        capabilities: [.power(PowerCapability())],
        state: DeviceState(
            values: [.power: .bool(true)],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: true,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    public static let frontDoorbell = Device(
        id: "sample.ring:front-doorbell",
        integrationID: ringIntegrationID,
        nativeID: "front-doorbell",
        roomID: RoomID(rawValue: "sample.room.outside"),
        name: "Front Doorbell",
        manufacturer: "Sample",
        model: "Video Doorbell",
        capabilities: [
            .camera(CameraCapability(supportsSnapshot: true, supportsLiveStream: false, supportsRecordingHistory: true)),
            .motionEvents(EventCapability(expiresAfterSeconds: 180)),
            .dingEvents(EventCapability(expiresAfterSeconds: 180)),
            .battery(BatteryCapability())
        ],
        state: DeviceState(
            values: [
                .batteryPercent: .int(84)
            ],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    public static let washingMachinePlug = Device(
        id: "sample.tapo:washing-machine-plug",
        integrationID: tapoIntegrationID,
        nativeID: "washing-machine-plug",
        roomID: RoomID(rawValue: "sample.room.office"),
        name: "Washing Machine Plug",
        manufacturer: "Sample",
        model: "Energy Plug",
        capabilities: [
            .power(PowerCapability()),
            .energyMetering(EnergyMeteringCapability(measurementKeys: [
                StateKey.energyWatts.rawValue,
                StateKey.todayEnergyKWh.rawValue,
                StateKey.monthEnergyKWh.rawValue
            ]))
        ],
        state: DeviceState(
            values: [
                .power: .bool(true),
                .energyWatts: .double(842.0),
                .todayEnergyKWh: .double(1.4),
                .monthEnergyKWh: .double(18.7)
            ],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .online,
        metadata: sampleMetadata
    )

    /// A sensor whose capability is known but whose current reading is not known.
    public static let gardenSensorUnknown = Device(
        id: "sample.tapo:garden-sensor",
        integrationID: tapoIntegrationID,
        nativeID: "garden-sensor",
        roomID: nil,
        name: "Garden Sensor",
        manufacturer: "Sample",
        model: "Temperature Sensor",
        capabilities: [
            .temperatureSensor(TemperatureSensorCapability()),
            .humiditySensor(HumiditySensorCapability()),
            .battery(BatteryCapability())
        ],
        state: DeviceState(
            values: [:],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .unknown,
        metadata: sampleMetadata
    )

    /// A device discovered with no currently modelled writable or readable capability.
    /// It must remain inert rather than gaining invented controls from its name.
    public static let legacyUnsupportedDevice = Device(
        id: "sample.tapo:legacy-device",
        integrationID: tapoIntegrationID,
        nativeID: "legacy-device",
        roomID: nil,
        name: "Legacy Device",
        manufacturer: "Sample",
        model: "Unmodelled Device",
        capabilities: [],
        state: DeviceState(
            values: [:],
            updatedAt: referenceDate,
            isReachable: true,
            isStale: false,
            source: "sample"
        ),
        connectivity: .unknown,
        metadata: sampleMetadata
    )

    public static let devices: [Device] = [
        kitchenLampOn,
        bedroomLampOff,
        hallThermostat,
        hallHotWater,
        officePlugOffline,
        porchLightStale,
        frontDoorbell,
        washingMachinePlug,
        gardenSensorUnknown,
        legacyUnsupportedDevice
    ]

    public static let integrations: [IntegrationInstance] = [
        IntegrationInstance(
            id: tapoIntegrationID,
            kind: .tapo,
            displayName: "Sample Tapo",
            health: AdapterHealth(state: .ready, updatedAt: referenceDate),
            updatedAt: referenceDate
        ),
        IntegrationInstance(
            id: hiveIntegrationID,
            kind: .hive,
            displayName: "Sample Hive",
            health: AdapterHealth(state: .ready, updatedAt: referenceDate),
            updatedAt: referenceDate
        ),
        IntegrationInstance(
            id: ringIntegrationID,
            kind: .ring,
            displayName: "Sample Ring",
            health: AdapterHealth(state: .degraded, message: "Sample delayed event history", updatedAt: referenceDate),
            updatedAt: referenceDate
        )
    ]

    public static let adapterHealth: [IntegrationID: AdapterHealth] = [
        tapoIntegrationID: AdapterHealth(state: .ready, updatedAt: referenceDate),
        hiveIntegrationID: AdapterHealth(state: .ready, updatedAt: referenceDate),
        ringIntegrationID: AdapterHealth(state: .degraded, message: "Sample delayed event history", updatedAt: referenceDate)
    ]
}
