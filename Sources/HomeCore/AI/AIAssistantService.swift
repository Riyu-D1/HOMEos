import Foundation

/// Narrow backend seam used by `AIAssistantService` after proposal validation,
/// both for immediate commands and commands released by durable confirmation.
/// Implementations must execute exactly one command and return its backend
/// result; callers can use this to route execution through a presentation-level
/// command pipeline without exposing AI provider credentials or proposal state.
public typealias AICommandExecutor = @Sendable (DeviceCommand, DeviceID) async throws -> CommandResult

public actor AIAssistantService {
    private let controller: HomeController
    private let persistence: PersistenceController
    private let provider: any AICommandProvider
    private let confirmationLifetime: TimeInterval
    private let maximumCommandCount: Int
    private let dateProvider: @Sendable () -> Date
    private let commandExecutor: AICommandExecutor

    public init(
        controller: HomeController,
        persistence: PersistenceController,
        provider: any AICommandProvider,
        confirmationLifetime: TimeInterval = 300,
        maximumCommandCount: Int = 10,
        dateProvider: @escaping @Sendable () -> Date = Date.init,
        commandExecutor: AICommandExecutor? = nil
    ) {
        self.controller = controller
        self.persistence = persistence
        self.provider = provider
        self.confirmationLifetime = confirmationLifetime
        self.maximumCommandCount = maximumCommandCount
        self.dateProvider = dateProvider
        self.commandExecutor = commandExecutor ?? { [controller] command, deviceID in
            try await controller.execute(command, on: deviceID)
        }
    }

    public func propose(prompt: String) async throws -> AICommandProposalOutcome {
        try await expireDueConfirmations()
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else {
            throw HomeCoreError.commandRejected("AI prompt cannot be empty")
        }

        let context = await makeSnapshotContext()
        let proposal = try await provider.proposeCommands(prompt: trimmedPrompt, snapshot: context.snapshot)
        guard proposal.commands.count <= maximumCommandCount else {
            throw HomeCoreError.commandRejected("AI proposed too many commands; maximum is \(maximumCommandCount)")
        }

        let actions = try proposal.commands.map { proposed in
            guard let device = context.devicesByReference[proposed.device] else {
                throw HomeCoreError.commandRejected("AI proposed an unknown device reference")
            }
            let command = try AICommandParser.parse(proposed.command)
            return AIAction(
                deviceID: device.id,
                deviceName: device.name,
                roomName: device.roomName,
                command: command
            )
        }
        try await validate(actions)

        let summary = proposal.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? fallbackSummary(for: actions) : proposal.summary
        guard !actions.isEmpty else {
            return .executed(summary: summary, results: [])
        }

        let requiresConfirmation = actions.count > 1 || actions.contains { $0.command.sensitivity == .sensitive }
        if requiresConfirmation {
            let now = dateProvider()
            let confirmation = AIPendingConfirmation(
                createdAt: now,
                expiresAt: now.addingTimeInterval(confirmationLifetime),
                summary: summary,
                commands: actions
            )
            try await persistence.saveAIConfirmation(confirmation)
            await controller.publish(HomeEvent(kind: .aiConfirmationRequested, summary: "AI confirmation requested: \(summary)", payload: confirmationPayload(confirmation)))
            return .confirmationRequired(confirmation)
        }

        let results = try await execute(actions)
        return .executed(summary: summary, results: results)
    }

    public func pendingConfirmations() async throws -> [AIPendingConfirmation] {
        try await expireDueConfirmations()
        return try await persistence.aiConfirmations(status: .pending)
    }

    public func confirmation(id: UUID) async throws -> AIPendingConfirmation? {
        try await expireDueConfirmations()
        return try await persistence.aiConfirmation(id: id)
    }

    public func approve(id: UUID) async throws -> [CommandResult] {
        try await expireDueConfirmations()
        guard let confirmation = try await persistence.aiConfirmation(id: id) else {
            throw HomeCoreError.notConfigured("Unknown AI confirmation \(id.uuidString)")
        }
        guard confirmation.status == .pending else {
            throw HomeCoreError.commandRejected("AI confirmation is \(confirmation.status.rawValue)")
        }
        guard confirmation.expiresAt > dateProvider() else {
            if let expiredConfirmation = try await persistence.transitionAIConfirmationStatus(id: id, from: .pending, to: .expired) {
                await controller.publish(HomeEvent(kind: .aiConfirmationExpired, summary: "AI confirmation expired: \(expiredConfirmation.summary)", payload: confirmationPayload(expiredConfirmation)))
            }
            throw HomeCoreError.commandRejected("AI confirmation has expired")
        }

        try await validate(confirmation.commands)
        guard let approvedConfirmation = try await persistence.transitionAIConfirmationStatus(id: id, from: .pending, to: .approved) else {
            throw HomeCoreError.commandRejected("AI confirmation decision changed before approval")
        }
        await controller.publish(HomeEvent(kind: .aiConfirmationApproved, summary: "AI confirmation approved: \(approvedConfirmation.summary)", payload: confirmationPayload(approvedConfirmation)))
        return try await execute(approvedConfirmation.commands)
    }

    public func reject(id: UUID) async throws {
        try await expireDueConfirmations()
        guard let confirmation = try await persistence.aiConfirmation(id: id) else {
            throw HomeCoreError.notConfigured("Unknown AI confirmation \(id.uuidString)")
        }
        guard confirmation.status == .pending else {
            throw HomeCoreError.commandRejected("AI confirmation is \(confirmation.status.rawValue)")
        }
        guard let rejectedConfirmation = try await persistence.transitionAIConfirmationStatus(id: id, from: .pending, to: .rejected) else {
            throw HomeCoreError.commandRejected("AI confirmation decision changed before rejection")
        }
        await controller.publish(HomeEvent(kind: .aiConfirmationRejected, summary: "AI confirmation rejected: \(rejectedConfirmation.summary)", payload: confirmationPayload(rejectedConfirmation)))
    }

    private func execute(_ actions: [AIAction]) async throws -> [CommandResult] {
        var results: [CommandResult] = []
        for action in actions {
            let result = try await commandExecutor(action.command, action.deviceID)
            results.append(result)
            if result.status == .rejected {
                throw HomeCoreError.commandRejected(result.message ?? "AI command was rejected")
            }
        }
        return results
    }

    private func validate(_ actions: [AIAction]) async throws {
        for action in actions {
            guard let device = await controller.device(id: action.deviceID) else {
                throw HomeCoreError.deviceUnavailable("AI target device \(action.deviceName) is no longer available")
            }
            try device.validate(action.command)
        }
    }

    private func expireDueConfirmations() async throws {
        try await Self.expireDueConfirmations(
            persistence: persistence,
            controller: controller,
            now: dateProvider()
        )
    }

    static func expireDueConfirmations(
        persistence: PersistenceController,
        controller: HomeController,
        now: Date
    ) async throws {
        for confirmation in try await persistence.aiConfirmations(status: .pending) where confirmation.expiresAt <= now {
            if let expiredConfirmation = try await persistence.transitionAIConfirmationStatus(id: confirmation.id, from: .pending, to: .expired) {
                await controller.publish(HomeEvent(kind: .aiConfirmationExpired, summary: "AI confirmation expired: \(expiredConfirmation.summary)", payload: confirmationPayload(expiredConfirmation)))
            }
        }
    }

    private func confirmationPayload(_ confirmation: AIPendingConfirmation) -> [String: StateValue] {
        Self.confirmationPayload(confirmation)
    }

    private static func confirmationPayload(_ confirmation: AIPendingConfirmation) -> [String: StateValue] {
        [
            "ai.confirmationID": .string(confirmation.id.uuidString),
            "ai.commandCount": .int(confirmation.commands.count),
            "ai.expiresAt": .double(confirmation.expiresAt.timeIntervalSince1970)
        ]
    }

    private func fallbackSummary(for actions: [AIAction]) -> String {
        guard !actions.isEmpty else { return "No device changes are needed" }
        return actions.map { "\($0.deviceName): \(describe($0.command))" }.joined(separator: "; ")
    }

    private func describe(_ command: DeviceCommand) -> String {
        switch command {
        case .setPower(let on): return on ? "turn on" : "turn off"
        case .setBrightness(let percent): return "set brightness to \(percent)%"
        case .setColorHSV(let hue, let saturation, let brightness): return "set colour H\(hue) S\(saturation)%\(brightness.map { " B\($0)%" } ?? "")"
        case .setColorTemperature(let kelvin, let brightness): return "set colour temperature to \(kelvin)K\(brightness.map { " at \($0)%" } ?? "")"
        case .setLightEffect(let effectID): return "set light effect \(effectID)"
        case .clearLightEffect: return "clear light effect"
        case .setThermostatSetpoint(let celsius): return "set heating to \(celsius)°C"
        case .setThermostatMode(let mode): return "set heating mode to \(mode.rawValue)"
        case .startHeatingBoost(let minutes, let target): return "boost heating to \(target)°C for \(minutes) minutes"
        case .stopHeatingBoost: return "stop heating boost"
        case .setHeatOnDemand(let enabled): return enabled ? "enable Heat on Demand" : "disable Heat on Demand"
        case .setHotWaterMode(let mode): return "set hot water mode to \(mode.rawValue)"
        case .startHotWaterBoost(let minutes): return "boost hot water for \(minutes) minutes"
        case .stopHotWaterBoost: return "stop hot water boost"
        case .setCameraLight(let on): return on ? "turn camera light on" : "turn camera light off"
        case .setSiren(let on): return on ? "turn siren on" : "turn siren off"
        }
    }

    private struct SnapshotContext {
        var snapshot: AIHomeSnapshot
        var devicesByReference: [String: (id: DeviceID, name: String, roomName: String?)]
    }

    private func makeSnapshotContext() async -> SnapshotContext {
        let homes = await controller.homes()
        let rooms = await controller.rooms()
        let devices = await controller.devices()
        let integrations = await controller.integrations()
        let integrationKinds = Dictionary(uniqueKeysWithValues: integrations.map { ($0.id, $0.kind.rawValue) })
        let roomNames = Dictionary(uniqueKeysWithValues: rooms.map { ($0.id, $0.name) })

        var devicesByReference: [String: (id: DeviceID, name: String, roomName: String?)] = [:]
        let exposedDevices = devices.map { device in
            let reference = UUID().uuidString.lowercased()
            let roomName = device.roomID.flatMap { roomNames[$0] }
            devicesByReference[reference] = (device.id, device.name, roomName)
            return AIExposedDevice(
                reference: reference,
                name: redactedDeviceName(device),
                roomName: roomName,
                integrationKind: integrationKinds[device.integrationID] ?? "unknown",
                capabilities: device.capabilities.map(capabilityDescriptor),
                state: device.state.values.reduce(into: [:]) { result, pair in
                    result[pair.key.rawValue] = jsonValue(pair.value)
                },
                connectivity: device.connectivity.rawValue,
                isReachable: device.state.isReachable,
                isStale: device.state.isStale
            )
        }
        let exposedRooms = rooms.map { room in
            AIExposedRoom(reference: UUID().uuidString.lowercased(), name: room.name)
        }
        let health = integrations.map {
            AIAdapterHealthSnapshot(integrationKind: $0.kind.rawValue, state: $0.health.state.rawValue)
        }
        let snapshot = AIHomeSnapshot(
            generatedAt: dateProvider(),
            homes: homes.map(\.name),
            rooms: exposedRooms,
            devices: exposedDevices,
            adapterHealth: health
        )
        return SnapshotContext(snapshot: snapshot, devicesByReference: devicesByReference)
    }

    private func redactedDeviceName(_ device: Device) -> String {
        let identifiers = [device.nativeID, device.id.rawValue]
        if identifiers.contains(where: { identifier in
            !identifier.isEmpty && device.name.localizedCaseInsensitiveContains(identifier)
        }) {
            return "Unnamed \(device.integrationID.rawValue) device"
        }
        return device.name
    }

    private func jsonValue(_ value: StateValue) -> JSONValue {
        switch value {
        case .bool(let bool): return .bool(bool)
        case .int(let int): return .number(Double(int))
        case .double(let double): return .number(double)
        case .string(let string): return .string(string)
        case .null: return .null
        }
    }

    private func capabilityDescriptor(_ capability: Capability) -> AICapabilityDescriptor {
        switch capability {
        case .power(let power):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: ["writable": .bool(power.isWritable)])
        case .brightness(let brightness):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: [
                "minimumPercent": .number(Double(brightness.minimumPercent)),
                "maximumPercent": .number(Double(brightness.maximumPercent))
            ])
        case .colorHSV(let color):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: ["maximumHueDegrees": .number(Double(color.maximumHueDegrees))])
        case .colorTemperature(let range):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: [
                "minimumKelvin": .number(Double(range.minimumKelvin)),
                "maximumKelvin": .number(Double(range.maximumKelvin))
            ])
        case .lightEffect(let effects):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: ["effectIDs": .array(effects.effectIDs.map { .string($0) })])
        case .thermostat(let thermostat):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: [
                "minimumCelsius": .number(thermostat.minimumCelsius),
                "maximumCelsius": .number(thermostat.maximumCelsius),
                "modes": .array(thermostat.modes.map { .string($0.rawValue) })
            ])
        case .heatingBoost(let boost):
            var constraints: [String: JSONValue] = [
                "minimumCelsius": .number(boost.minimumCelsius),
                "maximumCelsius": .number(boost.maximumCelsius)
            ]
            if let maximumMinutes = boost.maximumMinutes {
                constraints["maximumMinutes"] = .number(Double(maximumMinutes))
            }
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: constraints)
        case .hotWater(let hotWater):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: [
                "modes": .array(hotWater.modes.map { .string($0.rawValue) }),
                "supportsBoost": .bool(hotWater.supportsBoost)
            ])
        case .camera(let camera):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: [
                "supportsSnapshot": .bool(camera.supportsSnapshot),
                "supportsLiveStream": .bool(camera.supportsLiveStream),
                "supportsRecordingHistory": .bool(camera.supportsRecordingHistory)
            ])
        case .energyMetering(let metering):
            return AICapabilityDescriptor(kind: capability.kind.rawValue, constraints: ["measurementKeys": .array(metering.measurementKeys.map { .string($0) })])
        default:
            return AICapabilityDescriptor(kind: capability.kind.rawValue)
        }
    }
}
