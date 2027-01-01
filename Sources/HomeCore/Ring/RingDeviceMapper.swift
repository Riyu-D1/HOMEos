import Foundation

enum RingDeviceMapper {
    static func devices(from response: JSONValue, integrationID: IntegrationID) -> [Device] {
        var mapped: [Device] = []
        appendCameras(response["doorbots"]?.arrayValue ?? [], isDoorbot: true, integrationID: integrationID, into: &mapped)
        appendCameras(response["authorized_doorbots"]?.arrayValue ?? [], isDoorbot: true, integrationID: integrationID, into: &mapped)
        appendCameras(response["stickup_cams"]?.arrayValue ?? [], isDoorbot: false, integrationID: integrationID, into: &mapped)
        appendChimes(response["chimes"]?.arrayValue ?? [], integrationID: integrationID, into: &mapped)
        return mapped.sorted { $0.id.rawValue < $1.id.rawValue }
    }

    /// Ring Chime Pro is mapped as a truthful status accessory: HOMEos reports
    /// whether Ring says it is online, but does not pretend to control its
    /// chime, volume or Wi-Fi extender settings.
    private static func appendChimes(_ chimes: [JSONValue], integrationID: IntegrationID, into mapped: inout [Device]) {
        for chime in chimes {
            guard let id = chime["id"]?.intValue ?? chime["id"]?.stringValue.flatMap(Int.init) else { continue }
            let nativeID = String(id)
            let connection = chime["alerts"]?["connection"]?.stringValue ?? chime["status"]?.stringValue
            let online = connection != "offline"
            let kind = chime["kind"]?.stringValue ?? "chime"
            var metadata: [String: String] = [
                "ring.kind": kind,
                "ring.chime": "true",
                "ring.accessoryOnly": "true",
                "ring.doorbot": "false"
            ]
            if let connection, !connection.isEmpty {
                metadata["ring.connection"] = connection
            }
            let device = Device(
                id: DeviceID(integrationID: integrationID, nativeID: nativeID),
                integrationID: integrationID,
                nativeID: nativeID,
                name: chime["description"]?.stringValue ?? "Ring Chime \(nativeID)",
                manufacturer: "Ring",
                model: kind,
                firmwareVersion: chime["firmware_version"]?.stringValue,
                capabilities: [.connectivity(ConnectivityCapability())],
                state: DeviceState(values: [.online: .bool(online)], updatedAt: Date(), isReachable: online, isStale: false, source: "ring.cloud"),
                connectivity: online ? .online : .offline,
                metadata: metadata
            )
            mapped.append(device)
        }
    }

    static func events(from data: Data, deviceNativeID: String) throws -> [RingEventRecord] {
        guard let object = try? JSONSerialization.jsonObject(with: data), let events = object as? [[String: Any]] else {
            throw RingError.invalidResponse("Ring event history response was not a JSON array")
        }
        return events.compactMap { event in
            guard let id = jsonString(event["id"]) ?? jsonString(event["ding_id_str"]) ?? jsonString(event["ding_id"]),
                  let kind = event["kind"] as? String else { return nil }
            return RingEventRecord(
                id: id,
                deviceNativeID: deviceNativeID,
                kind: kind,
                state: event["state"] as? String,
                occurredAt: parseRingDate(event["created_at"] as? String),
                recordingStatus: (event["recording"] as? [String: Any])?["status"] as? String ?? event["recording_status"] as? String
            )
        }
    }

    private static func jsonString(_ value: Any?) -> String? {
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }

    private static func appendCameras(_ cameras: [JSONValue], isDoorbot: Bool, integrationID: IntegrationID, into mapped: inout [Device]) {
        for camera in cameras {
            guard let device = cameraDevice(from: camera, isDoorbot: isDoorbot, integrationID: integrationID) else { continue }
            mapped.append(device)
        }
    }

    private static func cameraDevice(from camera: JSONValue, isDoorbot: Bool, integrationID: IntegrationID) -> Device? {
        guard let id = camera["id"]?.intValue ?? camera["id"]?.stringValue.flatMap(Int.init) else { return nil }
        let nativeID = String(id)
        let online = camera["alerts"]?["connection"]?.stringValue != "offline"
        // Home Assistant/ring-doorbell treats `features.show_recordings` as
        // the authoritative cloud-recording entitlement. `subscribed` alone
        // is legacy account metadata and `enable_vod` can describe device
        // recording configuration, so neither is allowed to manufacture
        // recording support when the feature flag is absent or explicit false.
        let recordingEnabled = camera["features"]?["show_recordings"]?.boolValue == true
        // Ring refuses snapshots while motion detection is off (Modes or the
        // Record Motion setting), as ring-client-api's `snapshotsAreBlocked`.
        let snapshotsBlocked = camera["settings"]?["motion_detection_enabled"]?.boolValue == false
        let batteryAlert = camera["alerts"]?["battery"]?.stringValue
        // Ring refuses snapshots while the battery is empty, so HOMEos must
        // not keep requesting them automatically or offer a futile Start.
        let batteryEmpty = batteryAlert == "lowest"

        var capabilities: [Capability] = [
            .camera(CameraCapability(
                supportsSnapshot: !snapshotsBlocked && !batteryEmpty,
                supportsLiveStream: false,
                supportsRecordingHistory: recordingEnabled
            )),
            .connectivity(ConnectivityCapability())
        ]
        capabilities.append(.motionEvents(EventCapability(expiresAfterSeconds: 180)))
        if isDoorbot {
            capabilities.append(.dingEvents(EventCapability(expiresAfterSeconds: 180)))
        }
        if batteryPercentage(camera) != nil {
            capabilities.append(.battery(BatteryCapability()))
        }
        if camera["led_status"] != nil {
            capabilities.append(.cameraLight(CameraLightCapability()))
        }
        if camera["siren_status"] != nil {
            capabilities.append(.siren(SirenCapability()))
        }

        var values: [StateKey: StateValue] = [.online: .bool(online)]
        if let battery = batteryPercentage(camera) {
            values[.batteryPercent] = .int(battery)
        }
        if let rssi = camera["health"]?["rssi"]?.intValue {
            values[.signalStrength] = .int(rssi)
        }
        if let led = camera["led_status"]?.stringValue {
            values[.cameraLightOn] = .bool(led == "on")
        }
        if let secondsRemaining = camera["siren_status"]?["seconds_remaining"]?.intValue {
            values[.sirenActive] = .bool(secondsRemaining > 0)
        }

        var metadata: [String: String] = [
            "ring.kind": camera["kind"]?.stringValue ?? "unknown",
            "ring.locationID": camera["location_id"]?.stringValue ?? "",
            "ring.doorbot": isDoorbot ? "true" : "false"
        ]
        if recordingEnabled {
            metadata["ring.recordingEnabled"] = "true"
        }
        if camera["subscribed"]?.boolValue == false {
            metadata["ring.recordingSubscriptionInactive"] = "true"
        }
        if camera["settings"]?["sheila_settings"]?["local_storage_enabled"]?.boolValue == true {
            metadata["ring.edgeLocalStorage"] = "true"
        }
        if truthy(camera["settings"]?["video_settings"]?["encryption_enabled"]) {
            metadata["ring.videoEndToEndEncryption"] = "true"
        }
        if camera["settings"]?["live_view_disabled"]?.boolValue == true {
            metadata["ring.liveViewDisabled"] = "true"
        }
        if snapshotsBlocked {
            metadata["ring.snapshotsBlocked"] = "true"
        }
        if batteryEmpty {
            metadata["ring.batteryEmpty"] = "true"
        }
        if let batteryAlert, ["low", "lowest"].contains(batteryAlert) {
            metadata["ring.batteryAlert"] = batteryAlert
        }
        if let connection = camera["alerts"]?["connection"]?.stringValue, !connection.isEmpty {
            metadata["ring.connection"] = connection
        }
        if let powerMode = camera["settings"]?["power_mode"]?.stringValue, !powerMode.isEmpty {
            metadata["ring.powerMode"] = powerMode
        }

        return Device(
            id: DeviceID(integrationID: integrationID, nativeID: nativeID),
            integrationID: integrationID,
            nativeID: nativeID,
            name: camera["description"]?.stringValue ?? "Ring camera \(nativeID)",
            manufacturer: "Ring",
            model: camera["kind"]?.stringValue,
            firmwareVersion: camera["firmware_version"]?.stringValue ?? camera["health"]?["firmware_version"]?.stringValue,
            capabilities: capabilities,
            state: DeviceState(values: values, updatedAt: Date(), isReachable: online, isStale: false, source: "ring.cloud"),
            connectivity: online ? .online : .offline,
            metadata: metadata
        )
    }

    private static func batteryPercentage(_ camera: JSONValue) -> Int? {
        if let healthPercentage = camera["health"]?["battery_percentage"]?.intValue {
            return max(0, min(100, healthPercentage))
        }
        var total = 0
        var foundBatteryValue = false
        for key in ["battery_life", "battery_life_2"] {
            if let value = camera[key]?.intValue {
                total += value
                foundBatteryValue = true
            } else if let string = camera[key]?.stringValue, let value = Int(string) {
                total += value
                foundBatteryValue = true
            }
        }
        guard foundBatteryValue else { return nil }
        return max(0, min(100, total))
    }

    private static func truthy(_ value: JSONValue?) -> Bool {
        value?.boolValue == true || value?.intValue == 1
    }

    private static func parseRingDate(_ string: String?) -> Date? {
        guard let string else { return nil }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }
}
