import Foundation
import GRDB

public actor PersistenceController {
    private let dbQueue: DatabaseQueue
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let eventRetentionCount: Int
    private let eventRetentionAge: TimeInterval
    private let commandRetentionCount: Int
    private let commandRetentionAge: TimeInterval

    public init(
        path: String? = nil,
        eventRetentionCount: Int = 1_000,
        eventRetentionAge: TimeInterval = 7 * 24 * 60 * 60,
        commandRetentionCount: Int = 500,
        commandRetentionAge: TimeInterval = 30 * 24 * 60 * 60
    ) throws {
        try self.init(
            path: path,
            eventRetentionCount: eventRetentionCount,
            eventRetentionAge: eventRetentionAge,
            commandRetentionCount: commandRetentionCount,
            commandRetentionAge: commandRetentionAge,
            configuration: nil
        )
    }

    init(
        path: String? = nil,
        eventRetentionCount: Int = 1_000,
        eventRetentionAge: TimeInterval = 7 * 24 * 60 * 60,
        commandRetentionCount: Int = 500,
        commandRetentionAge: TimeInterval = 30 * 24 * 60 * 60,
        configuration: Configuration?
    ) throws {
        self.eventRetentionCount = eventRetentionCount
        self.eventRetentionAge = eventRetentionAge
        self.commandRetentionCount = commandRetentionCount
        self.commandRetentionAge = commandRetentionAge
        if let path {
            let url = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            var fileConfiguration = configuration ?? Configuration()
            fileConfiguration.journalMode = .wal
            dbQueue = try DatabaseQueue(path: path, configuration: fileConfiguration)
        } else if let configuration {
            dbQueue = try DatabaseQueue(configuration: configuration)
        } else {
            dbQueue = try DatabaseQueue()
        }
        encoder = JSONEncoder()
        decoder = JSONDecoder()
        var migrator = DatabaseMigrator()
        migrator.registerMigration("create-core-schema") { db in
            try db.execute(sql: """
                CREATE TABLE homes (
                    id TEXT PRIMARY KEY,
                    name TEXT NOT NULL,
                    createdAt REAL NOT NULL,
                    updatedAt REAL NOT NULL
                );
                CREATE TABLE rooms (
                    id TEXT PRIMARY KEY,
                    homeID TEXT NOT NULL,
                    name TEXT NOT NULL,
                    sortOrder INTEGER NOT NULL
                );
                CREATE TABLE integration_instances (
                    id TEXT PRIMARY KEY,
                    kind TEXT NOT NULL,
                    displayName TEXT NOT NULL,
                    isEnabled INTEGER NOT NULL,
                    configJSON TEXT NOT NULL,
                    healthJSON TEXT NOT NULL,
                    updatedAt REAL NOT NULL
                );
                CREATE TABLE devices (
                    id TEXT PRIMARY KEY,
                    integrationID TEXT NOT NULL,
                    nativeID TEXT NOT NULL,
                    roomID TEXT,
                    name TEXT NOT NULL,
                    manufacturer TEXT,
                    model TEXT,
                    firmwareVersion TEXT,
                    hardwareVersion TEXT,
                    capabilitiesJSON TEXT NOT NULL,
                    stateJSON TEXT NOT NULL,
                    connectivity TEXT NOT NULL,
                    metadataJSON TEXT NOT NULL,
                    updatedAt REAL NOT NULL
                );
                CREATE INDEX idx_devices_integration ON devices(integrationID);
                CREATE TABLE events (
                    id TEXT PRIMARY KEY,
                    kind TEXT NOT NULL,
                    integrationID TEXT,
                    deviceID TEXT,
                    occurredAt REAL NOT NULL,
                    summary TEXT NOT NULL,
                    payloadJSON TEXT NOT NULL
                );
                CREATE INDEX idx_events_time ON events(occurredAt);
                CREATE TABLE commands (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    deviceID TEXT NOT NULL,
                    commandJSON TEXT NOT NULL,
                    status TEXT NOT NULL,
                    refreshPerformed INTEGER NOT NULL,
                    message TEXT,
                    completedAt REAL NOT NULL
                );
                CREATE INDEX idx_commands_time ON commands(completedAt);
                CREATE TABLE settings (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                CREATE TABLE ai_pending_confirmations (
                    id TEXT PRIMARY KEY,
                    createdAt REAL NOT NULL,
                    expiresAt REAL NOT NULL,
                    summary TEXT NOT NULL,
                    commandsJSON TEXT NOT NULL,
                    status TEXT NOT NULL
                );
                """)
        }
        try migrator.migrate(dbQueue)
    }

    public func saveHome(_ home: Home) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO homes (id, name, createdAt, updatedAt) VALUES (?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, updatedAt = excluded.updatedAt
                """, arguments: [home.id.rawValue, home.name, home.createdAt.timeIntervalSince1970, home.updatedAt.timeIntervalSince1970])
        }
    }

    public func homes() throws -> [Home] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM homes ORDER BY name").map { row in
                Home(
                    id: HomeID(rawValue: row["id"]),
                    name: row["name"],
                    createdAt: Date(timeIntervalSince1970: row["createdAt"]),
                    updatedAt: Date(timeIntervalSince1970: row["updatedAt"])
                )
            }
        }
    }

    public func saveRoom(_ room: Room) throws {
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO rooms (id, homeID, name, sortOrder) VALUES (?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET homeID = excluded.homeID, name = excluded.name, sortOrder = excluded.sortOrder
                """, arguments: [room.id.rawValue, room.homeID.rawValue, room.name, room.sortOrder])
        }
    }

    public func rooms() throws -> [Room] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM rooms ORDER BY sortOrder, name").map { row in
                Room(id: RoomID(rawValue: row["id"]), homeID: HomeID(rawValue: row["homeID"]), name: row["name"], sortOrder: row["sortOrder"])
            }
        }
    }

    public func deleteRoomAndUnassignDevices(id: RoomID) throws {
        try dbQueue.write { db in
            try db.execute(sql: "UPDATE devices SET roomID = NULL WHERE roomID = ?", arguments: [id.rawValue])
            try db.execute(sql: "DELETE FROM rooms WHERE id = ?", arguments: [id.rawValue])
        }
    }

    public func saveIntegration(_ integration: IntegrationInstance) throws {
        let configJSON = String(data: try encoder.encode(integration.config), encoding: .utf8) ?? "{}"
        let healthJSON = String(data: try encoder.encode(integration.health), encoding: .utf8) ?? "{}"
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO integration_instances (id, kind, displayName, isEnabled, configJSON, healthJSON, updatedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    kind = excluded.kind,
                    displayName = excluded.displayName,
                    isEnabled = excluded.isEnabled,
                    configJSON = excluded.configJSON,
                    healthJSON = excluded.healthJSON,
                    updatedAt = excluded.updatedAt
                """, arguments: [integration.id.rawValue, integration.kind.rawValue, integration.displayName, integration.isEnabled, configJSON, healthJSON, integration.updatedAt.timeIntervalSince1970])
        }
    }

    public func integrations() throws -> [IntegrationInstance] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM integration_instances ORDER BY displayName").map { row in
                let configData = (row["configJSON"] as String).data(using: .utf8) ?? Data()
                let healthData = (row["healthJSON"] as String).data(using: .utf8) ?? Data()
                return IntegrationInstance(
                    id: IntegrationID(rawValue: row["id"]),
                    kind: IntegrationKind(rawValue: row["kind"]) ?? .tapo,
                    displayName: row["displayName"],
                    isEnabled: (row["isEnabled"] as Int) != 0,
                    config: (try? decoder.decode([String: String].self, from: configData)) ?? [:],
                    health: (try? decoder.decode(AdapterHealth.self, from: healthData)) ?? .notConfigured,
                    updatedAt: Date(timeIntervalSince1970: row["updatedAt"])
                )
            }
        }
    }

    public func deleteIntegrationAndDevices(id: IntegrationID) throws {
        try dbQueue.write { db in
            try db.execute(sql: "DELETE FROM integration_instances WHERE id = ?", arguments: [id.rawValue])
            try db.execute(sql: "DELETE FROM devices WHERE integrationID = ?", arguments: [id.rawValue])
        }
    }

    public func saveDevice(_ device: Device) throws {
        let capabilitiesJSON = String(data: try encoder.encode(device.capabilities), encoding: .utf8) ?? "[]"
        let stateJSON = String(data: try encoder.encode(device.state), encoding: .utf8) ?? "{}"
        let metadataJSON = String(data: try encoder.encode(device.metadata), encoding: .utf8) ?? "{}"
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO devices (
                    id, integrationID, nativeID, roomID, name, manufacturer, model, firmwareVersion, hardwareVersion,
                    capabilitiesJSON, stateJSON, connectivity, metadataJSON, updatedAt
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    integrationID = excluded.integrationID,
                    nativeID = excluded.nativeID,
                    roomID = excluded.roomID,
                    name = excluded.name,
                    manufacturer = excluded.manufacturer,
                    model = excluded.model,
                    firmwareVersion = excluded.firmwareVersion,
                    hardwareVersion = excluded.hardwareVersion,
                    capabilitiesJSON = excluded.capabilitiesJSON,
                    stateJSON = excluded.stateJSON,
                    connectivity = excluded.connectivity,
                    metadataJSON = excluded.metadataJSON,
                    updatedAt = excluded.updatedAt
                """, arguments: [
                    device.id.rawValue,
                    device.integrationID.rawValue,
                    device.nativeID,
                    device.roomID?.rawValue,
                    device.name,
                    device.manufacturer,
                    device.model,
                    device.firmwareVersion,
                    device.hardwareVersion,
                    capabilitiesJSON,
                    stateJSON,
                    device.connectivity.rawValue,
                    metadataJSON,
                    device.state.updatedAt.timeIntervalSince1970
                ])
        }
    }

    public func devices() throws -> [Device] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM devices ORDER BY name").compactMap { row in
                decodeDevice(row: row)
            }
        }
    }

    public func device(id: DeviceID) throws -> Device? {
        try dbQueue.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM devices WHERE id = ?", arguments: [id.rawValue]) else {
                return nil
            }
            return decodeDevice(row: row)
        }
    }

    private func decodeDevice(row: Row) -> Device? {
        guard let capabilitiesData = (row["capabilitiesJSON"] as String).data(using: .utf8),
              let stateData = (row["stateJSON"] as String).data(using: .utf8),
              let metadataData = (row["metadataJSON"] as String).data(using: .utf8),
              let capabilities = try? decoder.decode([Capability].self, from: capabilitiesData),
              let state = try? decoder.decode(DeviceState.self, from: stateData),
              let metadata = try? decoder.decode([String: String].self, from: metadataData) else {
            return nil
        }
        return Device(
            id: DeviceID(rawValue: row["id"]),
            integrationID: IntegrationID(rawValue: row["integrationID"]),
            nativeID: row["nativeID"],
            roomID: (row["roomID"] as String?).map(RoomID.init(rawValue:)),
            name: row["name"],
            manufacturer: row["manufacturer"],
            model: row["model"],
            firmwareVersion: row["firmwareVersion"],
            hardwareVersion: row["hardwareVersion"],
            capabilities: capabilities,
            state: state,
            connectivity: DeviceConnectivity(rawValue: row["connectivity"]) ?? .unknown,
            metadata: metadata
        )
    }

    public func appendEvent(_ event: HomeEvent) throws {
        let payloadJSON = String(data: try encoder.encode(event.payload), encoding: .utf8) ?? "{}"
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT OR REPLACE INTO events (id, kind, integrationID, deviceID, occurredAt, summary, payloadJSON)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """, arguments: [event.id.uuidString, event.kind.rawValue, event.integrationID?.rawValue, event.deviceID?.rawValue, event.occurredAt.timeIntervalSince1970, event.summary, payloadJSON])
            try pruneEvents(in: db, keeping: eventRetentionCount, olderThan: Date().addingTimeInterval(-eventRetentionAge))
        }
    }

    public func recentEvents(limit: Int = 100) throws -> [HomeEvent] {
        try dbQueue.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM events ORDER BY occurredAt DESC LIMIT ?", arguments: [limit]).compactMap { row in
                guard let idString = row["id"] as String?,
                      let id = UUID(uuidString: idString),
                      let payloadData = (row["payloadJSON"] as String).data(using: .utf8),
                      let payload = try? decoder.decode([String: StateValue].self, from: payloadData) else {
                    return nil
                }
                return HomeEvent(
                    id: id,
                    kind: HomeEventKind(rawValue: row["kind"]) ?? .diagnostic,
                    integrationID: (row["integrationID"] as String?).map(IntegrationID.init(rawValue:)),
                    deviceID: (row["deviceID"] as String?).map(DeviceID.init(rawValue:)),
                    occurredAt: Date(timeIntervalSince1970: row["occurredAt"]),
                    summary: row["summary"],
                    payload: payload
                )
            }
        }
    }

    public func pruneEvents(keeping count: Int) throws {
        try dbQueue.write { db in
            try pruneEvents(in: db, keeping: count)
        }
    }

    private func pruneEvents(in db: Database, keeping count: Int, olderThan cutoff: Date? = nil) throws {
        if let cutoff {
            try db.execute(sql: "DELETE FROM events WHERE occurredAt < ?", arguments: [cutoff.timeIntervalSince1970])
        }
        guard count >= 0 else { return }
        try db.execute(sql: """
            DELETE FROM events WHERE id NOT IN (
                SELECT id FROM events ORDER BY occurredAt DESC LIMIT ?
            )
            """, arguments: [count])
    }

    public func saveCommandResult(_ result: CommandResult) throws {
        let commandJSON = String(data: try encoder.encode(result.command), encoding: .utf8) ?? "{}"
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO commands (deviceID, commandJSON, status, refreshPerformed, message, completedAt)
                VALUES (?, ?, ?, ?, ?, ?)
                """, arguments: [result.deviceID.rawValue, commandJSON, result.status.rawValue, result.refreshPerformed, result.message, result.completedAt.timeIntervalSince1970])
            try pruneCommandResults(in: db, keeping: commandRetentionCount, olderThan: Date().addingTimeInterval(-commandRetentionAge))
        }
    }

    public func pruneCommandResults(keeping count: Int) throws {
        try dbQueue.write { db in
            try pruneCommandResults(in: db, keeping: count)
        }
    }

    private func pruneCommandResults(in db: Database, keeping count: Int, olderThan cutoff: Date? = nil) throws {
        if let cutoff {
            try db.execute(sql: "DELETE FROM commands WHERE completedAt < ?", arguments: [cutoff.timeIntervalSince1970])
        }
        guard count >= 0 else { return }
        try db.execute(sql: """
            DELETE FROM commands WHERE id NOT IN (
                SELECT id FROM commands ORDER BY completedAt DESC LIMIT ?
            )
            """, arguments: [count])
    }

    func eventCount() throws -> Int {
        try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM events") ?? 0
        }
    }

    func commandResultCount() throws -> Int {
        try dbQueue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM commands") ?? 0
        }
    }


    public func saveAIConfirmation(_ confirmation: AIPendingConfirmation) throws {
        let commandsJSON = String(data: try encoder.encode(confirmation.commands), encoding: .utf8) ?? "[]"
        try dbQueue.write { db in
            try db.execute(sql: """
                INSERT INTO ai_pending_confirmations (id, createdAt, expiresAt, summary, commandsJSON, status)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET
                    createdAt = excluded.createdAt,
                    expiresAt = excluded.expiresAt,
                    summary = excluded.summary,
                    commandsJSON = excluded.commandsJSON,
                    status = excluded.status
                """, arguments: [
                    confirmation.id.uuidString,
                    confirmation.createdAt.timeIntervalSince1970,
                    confirmation.expiresAt.timeIntervalSince1970,
                    confirmation.summary,
                    commandsJSON,
                    confirmation.status.rawValue
                ])
        }
    }


    public func transitionAIConfirmationStatus(id: UUID, from expectedStatus: AIConfirmationStatus, to newStatus: AIConfirmationStatus) throws -> AIPendingConfirmation? {
        try dbQueue.write { db in
            try db.execute(
                sql: "UPDATE ai_pending_confirmations SET status = ? WHERE id = ? AND status = ?",
                arguments: [newStatus.rawValue, id.uuidString, expectedStatus.rawValue]
            )
            guard db.changesCount > 0 else { return nil }
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM ai_pending_confirmations WHERE id = ?", arguments: [id.uuidString]) else {
                throw HomeCoreError.persistence("AI confirmation disappeared during status update")
            }
            return decodeAIConfirmation(row: row)
        }
    }

    public func aiConfirmation(id: UUID) throws -> AIPendingConfirmation? {
        try dbQueue.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT * FROM ai_pending_confirmations WHERE id = ?", arguments: [id.uuidString]) else {
                return nil
            }
            return decodeAIConfirmation(row: row)
        }
    }

    public func aiConfirmations(status: AIConfirmationStatus? = nil) throws -> [AIPendingConfirmation] {
        try dbQueue.read { db in
            let rows: [Row]
            if let status {
                rows = try Row.fetchAll(db, sql: "SELECT * FROM ai_pending_confirmations WHERE status = ? ORDER BY createdAt DESC", arguments: [status.rawValue])
            } else {
                rows = try Row.fetchAll(db, sql: "SELECT * FROM ai_pending_confirmations ORDER BY createdAt DESC")
            }
            return rows.compactMap(decodeAIConfirmation(row:))
        }
    }

    private func decodeAIConfirmation(row: Row) -> AIPendingConfirmation? {
        guard let idString = row["id"] as String?,
              let id = UUID(uuidString: idString),
              let commandsData = (row["commandsJSON"] as String).data(using: .utf8),
              let commands = try? decoder.decode([AIAction].self, from: commandsData),
              let status = AIConfirmationStatus(rawValue: row["status"]) else {
            return nil
        }
        return AIPendingConfirmation(
            id: id,
            createdAt: Date(timeIntervalSince1970: row["createdAt"]),
            expiresAt: Date(timeIntervalSince1970: row["expiresAt"]),
            summary: row["summary"],
            commands: commands,
            status: status
        )
    }

    public func setting(forKey key: String) throws -> String? {
        try dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [key])
        }
    }

    /// Reads a small coherent group of settings in one database read. Missing
    /// keys are absent from the result. Keeping grouped reads inside one queue
    /// access avoids cross-field snapshots when another actor writes the group.
    public func settings(forKeys keys: [String]) throws -> [String: String] {
        try dbQueue.read { db in
            var values: [String: String] = [:]
            for key in keys {
                if let value = try String.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [key]) {
                    values[key] = value
                }
            }
            return values
        }
    }

    public func setSetting(_ value: String?, forKey key: String) throws {
        try dbQueue.write { db in
            if let value {
                try db.execute(sql: "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", arguments: [key, value])
            } else {
                try db.execute(sql: "DELETE FROM settings WHERE key = ?", arguments: [key])
            }
        }
    }

    /// Atomically replaces a small group of independent settings values. Nil
    /// values delete their keys. This is intended for coherent non-secret
    /// configuration groups such as the AI provider selection.
    public func setSettings(_ values: [String: String?]) throws {
        try dbQueue.write { db in
            for (key, value) in values {
                if let value {
                    try db.execute(sql: "INSERT OR REPLACE INTO settings (key, value) VALUES (?, ?)", arguments: [key, value])
                } else {
                    try db.execute(sql: "DELETE FROM settings WHERE key = ?", arguments: [key])
                }
            }
        }
    }
}
