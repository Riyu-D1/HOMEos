import Foundation
import Testing
@testable import HomeCore

struct ScriptedAIProvider: AICommandProvider {
    let handler: @Sendable (String, AIHomeSnapshot) async throws -> AIProviderProposal

    func proposeCommands(prompt: String, snapshot: AIHomeSnapshot) async throws -> AIProviderProposal {
        try await handler(prompt, snapshot)
    }
}

actor AISnapshotRecorder {
    private(set) var snapshots: [AIHomeSnapshot] = []
    private(set) var prompts: [String] = []

    func record(prompt: String, snapshot: AIHomeSnapshot) {
        prompts.append(prompt)
        snapshots.append(snapshot)
    }
}

actor AICommandExecutorRecorder {
    private(set) var calls: [(command: DeviceCommand, deviceID: DeviceID)] = []

    func record(command: DeviceCommand, deviceID: DeviceID) {
        calls.append((command, deviceID))
    }
}

struct AIAssistantServiceTests {
    private func makeController(device: Device) async throws -> (HomeController, PersistenceController, MockAdapter) {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let adapter = MockAdapter(device: device)
        await controller.registerAdapter(adapter)
        try await adapter.refreshAll()
        for _ in 0..<20 {
            if await controller.device(id: device.id) != nil { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        return (controller, persistence, adapter)
    }

    private func powerDevice(power: Bool = true) -> Device {
        var state = DeviceState()
        state[.power] = .bool(power)
        return Device(
            id: DeviceID(integrationID: "mock", nativeID: "plug-native-secret"),
            integrationID: "mock",
            nativeID: "plug-native-secret",
            name: "Office plug",
            capabilities: [.power(PowerCapability())],
            state: state,
            metadata: ["serial": "native-serial-secret"]
        )
    }

    @Test func singleNormalCommandExecutesImmediatelyWithoutConfirmation() async throws {
        let device = powerDevice()
        let (controller, persistence, _) = try await makeController(device: device)
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Turn off the office plug", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("setPower"), "value": .bool(false)]))
                ])
            }
        )

        let outcome = try await service.propose(prompt: "turn off the office plug")
        guard case .executed(let summary, let results) = outcome else {
            Issue.record("Expected immediate execution, got \(outcome)")
            return
        }
        #expect(summary == "Turn off the office plug")
        #expect(results.count == 1)
        #expect(results.first?.status == .completed)
        #expect(try await service.pendingConfirmations().isEmpty)
    }

    @Test func controllerFactoryThreadsInjectedCommandExecutorWithoutAdapterExecution() async throws {
        let device = powerDevice()
        let (controller, _, adapter) = try await makeController(device: device)
        let recorder = AICommandExecutorRecorder()
        let service = await controller.makeAIAssistantService(
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Turn off the office plug", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("setPower"), "value": .bool(false)]))
                ])
            },
            commandExecutor: { command, deviceID in
                await recorder.record(command: command, deviceID: deviceID)
                return CommandResult(
                    deviceID: deviceID,
                    command: command,
                    status: .completed,
                    refreshPerformed: true,
                    message: "scripted executor result"
                )
            }
        )

        let outcome = try await service.propose(prompt: "turn off the office plug")
        guard case .executed(_, let results) = outcome else {
            Issue.record("Expected immediate execution through the injected executor, got \(outcome)")
            return
        }
        #expect(results.count == 1)
        #expect(results.first?.status == .completed)
        #expect(results.first?.message == "scripted executor result")

        let calls = await recorder.calls
        #expect(calls.count == 1)
        #expect(calls.first?.command == .setPower(false))
        #expect(calls.first?.deviceID == device.id)
        #expect(await adapter.executionCallCount() == 0)
    }


    @Test func parserSupportsHeatOnDemandCommand() throws {
        #expect(try AICommandParser.parse(.object(["type": .string("setHeatOnDemand"), "value": .bool(true)])) == .setHeatOnDemand(true))
    }

    @Test func parserRejectsOversizedWholeNumbersWithoutCrashing() async throws {
        do {
            _ = try AICommandParser.parse(.object(["type": .string("setBrightness"), "percent": .number(1e100)]))
            Issue.record("Expected oversized brightness rejection")
        } catch let error as AICommandParseError {
            #expect(error == .missingField("percent"))
        }
    }


    @Test func parserRejectsMalformedOptionalBrightnessInsteadOfDroppingIt() async throws {
        for type in ["setColorHSV", "setColorTemperature"] {
            var fields: [String: JSONValue] = ["type": .string(type), "brightness": .number(50.5)]
            if type == "setColorHSV" {
                fields["hue"] = .number(120)
                fields["saturation"] = .number(80)
            } else {
                fields["kelvin"] = .number(4000)
            }
            do {
                _ = try AICommandParser.parse(.object(fields))
                Issue.record("Expected malformed brightness rejection for \(type)")
            } catch let error as AICommandParseError {
                #expect(error == .invalidField("brightness"))
            }
        }
    }

    @Test func sensitiveCommandRequiresApprovalThenExecutesStoredCommand() async throws {
        var state = DeviceState()
        state[.targetTemperatureCelsius] = .double(18)
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "thermostat"),
            integrationID: "mock",
            nativeID: "thermostat",
            name: "Hall thermostat",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 30))],
            state: state
        )
        let (controller, persistence, _) = try await makeController(device: device)
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Set hall heating to 21°C", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("setThermostatSetpoint"), "celsius": .number(21)]))
                ])
            }
        )

        let outcome = try await service.propose(prompt: "warm the hall")
        guard case .confirmationRequired(let confirmation) = outcome else {
            Issue.record("Expected confirmation, got \(outcome)")
            return
        }
        #expect(confirmation.commands.count == 1)
        #expect(confirmation.commands.first?.command == .setThermostatSetpoint(celsius: 21))
        #expect(confirmation.status == .pending)
        #expect(try await service.pendingConfirmations().count == 1)

        let restoredService = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, _ in AIProviderProposal(summary: "unused") }
        )
        let results = try await restoredService.approve(id: confirmation.id)
        #expect(results.count == 1)
        let stored = try #require(try await persistence.aiConfirmation(id: confirmation.id))
        #expect(stored.status == .approved)
        let eventKinds = await controller.recentEvents(limit: 100).map(\.kind)
        #expect(eventKinds.contains(.aiConfirmationRequested))
        #expect(eventKinds.contains(.aiConfirmationApproved))
    }

    @Test func controllerPendingConfirmationsRestoreAndExpireWithoutConfiguredProvider() async throws {
        final class MutableDate: @unchecked Sendable {
            var date = Date(timeIntervalSince1970: 1_000)
        }
        let mutableDate = MutableDate()
        var state = DeviceState()
        state[.targetTemperatureCelsius] = .double(18)
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "restore-thermostat"),
            integrationID: "mock",
            nativeID: "restore-thermostat",
            name: "Hall thermostat",
            capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 30))],
            state: state
        )
        let (controller, persistence, _) = try await makeController(device: device)
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Set hall heating to 21°C", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("setThermostatSetpoint"), "celsius": .number(21)]))
                ])
            },
            confirmationLifetime: 10,
            dateProvider: { mutableDate.date }
        )

        let outcome = try await service.propose(prompt: "warm the hall")
        guard case .confirmationRequired(let confirmation) = outcome else {
            Issue.record("Expected confirmation, got \(outcome)")
            return
        }
        #expect(try await controller.pendingAIConfirmations(now: mutableDate.date).map(\.id) == [confirmation.id])

        mutableDate.date = mutableDate.date.addingTimeInterval(11)
        #expect(try await controller.pendingAIConfirmations(now: mutableDate.date).isEmpty)
        #expect(try await persistence.aiConfirmation(id: confirmation.id)?.status == .expired)
        #expect(await controller.recentEvents(limit: 100).map(\.kind).contains(.aiConfirmationExpired))

        do {
            _ = try await controller.makeConfiguredAIAssistantService()
            Issue.record("Expected provider construction to remain unconfigured")
        } catch {
            #expect(String(describing: error).contains("Choose an AI provider"))
        }
    }

    @Test func rejectedConfirmationIsPersistedAndCannotExecute() async throws {
        let device = powerDevice()
        let (controller, persistence, _) = try await makeController(device: device)
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Change two things", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("setPower"), "value": .bool(false)])),
                    AIProviderCommand(device: reference, command: .object(["type": .string("setPower"), "value": .bool(true)]))
                ])
            }
        )

        let outcome = try await service.propose(prompt: "toggle twice")
        guard case .confirmationRequired(let confirmation) = outcome else {
            Issue.record("Expected bulk confirmation, got \(outcome)")
            return
        }
        try await service.reject(id: confirmation.id)
        #expect(try await persistence.aiConfirmation(id: confirmation.id)?.status == .rejected)
        do {
            _ = try await service.approve(id: confirmation.id)
            Issue.record("Expected rejected confirmation approval to fail")
        } catch {
            #expect(String(describing: error).contains("rejected"))
        }
    }


    @Test func concurrentConfirmationDecisionsProduceSingleWinner() async throws {
        let persistence = try PersistenceController()
        let controller = HomeController(persistence: persistence, credentialStore: InMemoryCredentialStore())
        try await controller.start()
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, _ in AIProviderProposal(summary: "unused") }
        )
        let confirmation = AIPendingConfirmation(
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(300),
            summary: "Race test",
            commands: []
        )
        try await persistence.saveAIConfirmation(confirmation)

        let successes = await withTaskGroup(of: Bool.self) { group in
            for index in 0..<30 {
                group.addTask {
                    do {
                        if index.isMultiple(of: 2) {
                            _ = try await service.approve(id: confirmation.id)
                        } else {
                            try await service.reject(id: confirmation.id)
                        }
                        return true
                    } catch {
                        return false
                    }
                }
            }
            var count = 0
            for await succeeded in group where succeeded {
                count += 1
            }
            return count
        }

        #expect(successes == 1)
        let final = try #require(try await persistence.aiConfirmation(id: confirmation.id))
        #expect(final.status == .approved || final.status == .rejected)
    }


    @Test func approvedBatchStopsWhenAdapterRejectsACommand() async throws {
        var state = DeviceState()
        state[.power] = .bool(true)
        let device = Device(
            id: DeviceID(integrationID: "mock", nativeID: "combo"),
            integrationID: "mock",
            nativeID: "combo",
            name: "Combo device",
            capabilities: [.power(PowerCapability()), .heatingBoost(HeatingBoostCapability())],
            state: state
        )
        let (controller, persistence, adapter) = try await makeController(device: device)
        await adapter.reject(.stopHeatingBoost)
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Stop boost and toggle power", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("stopHeatingBoost")])),
                    AIProviderCommand(device: reference, command: .object(["type": .string("setPower"), "value": .bool(false)]))
                ])
            }
        )

        let outcome = try await service.propose(prompt: "stop boost and turn it off")
        guard case .confirmationRequired(let confirmation) = outcome else {
            Issue.record("Expected confirmation, got \(outcome)")
            return
        }
        do {
            _ = try await service.approve(id: confirmation.id)
            Issue.record("Expected adapter rejection to stop the approved batch")
        } catch {
            #expect(String(describing: error).contains("Command rejected by mock"))
        }
        #expect(await adapter.executedCommands == [.stopHeatingBoost])
        #expect(try await persistence.aiConfirmation(id: confirmation.id)?.status == .approved)
    }

    @Test func expiredConfirmationIsMarkedAndRejectedForApproval() async throws {
        final class MutableDate: @unchecked Sendable {
            var date = Date(timeIntervalSince1970: 1_000)
        }
        let mutableDate = MutableDate()
        var sirenDevice = powerDevice()
        sirenDevice.capabilities.append(.siren(SirenCapability()))
        let (sirenController, sirenPersistence, _) = try await makeController(device: sirenDevice)
        let sirenService = AIAssistantService(
            controller: sirenController,
            persistence: sirenPersistence,
            provider: ScriptedAIProvider { _, snapshot in
                let reference = try #require(snapshot.devices.first?.reference)
                return AIProviderProposal(summary: "Turn on the siren", commands: [
                    AIProviderCommand(device: reference, command: .object(["type": .string("setSiren"), "value": .bool(true)]))
                ])
            },
            confirmationLifetime: 10,
            dateProvider: { mutableDate.date }
        )
        let outcome = try await sirenService.propose(prompt: "sound the siren")
        guard case .confirmationRequired(let confirmation) = outcome else {
            Issue.record("Expected confirmation, got \(outcome)")
            return
        }
        mutableDate.date = mutableDate.date.addingTimeInterval(11)
        #expect(try await sirenService.pendingConfirmations().isEmpty)
        #expect(try await sirenPersistence.aiConfirmation(id: confirmation.id)?.status == .expired)
        do {
            _ = try await sirenService.approve(id: confirmation.id)
            Issue.record("Expected expired confirmation approval to fail")
        } catch {
            #expect(String(describing: error).contains("expired"))
        }
    }

    @Test func malformedUnknownAndInvalidCommandsFailBeforeExecution() async throws {
        let device = powerDevice()
        let (controller, persistence, _) = try await makeController(device: device)

        let unknown = AIAssistantService(controller: controller, persistence: persistence, provider: ScriptedAIProvider { _, _ in
            AIProviderProposal(summary: "bad", commands: [AIProviderCommand(device: "invented", command: .object(["type": .string("setPower"), "value": .bool(false)]))])
        })
        do {
            _ = try await unknown.propose(prompt: "turn it off")
            Issue.record("Expected unknown reference rejection")
        } catch {
            #expect(String(describing: error).contains("unknown device reference"))
        }

        let invalid = AIAssistantService(controller: controller, persistence: persistence, provider: ScriptedAIProvider { _, snapshot in
            let reference = try #require(snapshot.devices.first?.reference)
            return AIProviderProposal(summary: "bad", commands: [AIProviderCommand(device: reference, command: .object(["type": .string("setBrightness"), "percent": .number(50)]))])
        })
        do {
            _ = try await invalid.propose(prompt: "dim it")
            Issue.record("Expected unsupported capability rejection")
        } catch let error as CommandValidationError {
            #expect(error == .unsupportedCapability(.brightness))
        }
    }

    @Test func providerSnapshotIsRedactedAndContainsOnlyOpaqueReferences() async throws {
        let device = powerDevice()
        let (controller, persistence, _) = try await makeController(device: device)
        let recorder = AISnapshotRecorder()
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { prompt, snapshot in
                await recorder.record(prompt: prompt, snapshot: snapshot)
                return AIProviderProposal(summary: "No changes")
            }
        )

        _ = try await service.propose(prompt: "what is the office plug doing?")
        let snapshot = try #require(await recorder.snapshots.first)
        let encoded = String(data: try JSONEncoder().encode(snapshot), encoding: .utf8) ?? ""
        #expect(!encoded.contains("plug-native-secret"))
        #expect(!encoded.contains("native-serial-secret"))
        #expect(!encoded.contains("mock:plug-native-secret"))
        #expect(encoded.contains("Office plug"))
        #expect(snapshot.devices.first?.reference != device.id.rawValue)
        #expect(snapshot.devices.first?.capabilities.first?.kind == "power")
    }

    @Test func providerSnapshotRedactsIDBasedFallbackNames() async throws {
        var device = powerDevice()
        device.name = "Ring camera plug-native-secret"
        let (controller, persistence, _) = try await makeController(device: device)
        let recorder = AISnapshotRecorder()
        let service = AIAssistantService(
            controller: controller,
            persistence: persistence,
            provider: ScriptedAIProvider { prompt, snapshot in
                await recorder.record(prompt: prompt, snapshot: snapshot)
                return AIProviderProposal(summary: "No changes")
            }
        )

        _ = try await service.propose(prompt: "status")
        let snapshot = try #require(await recorder.snapshots.first)
        let encoded = String(data: try JSONEncoder().encode(snapshot), encoding: .utf8) ?? ""
        #expect(snapshot.devices.first?.name == "Unnamed mock device")
        #expect(!encoded.contains("plug-native-secret"))
    }


    @Test func providerPromptDoesNotAdvertiseUnsupportedHiveCombinedColourTemperatureWrite() throws {
        #expect(!AIProviderSupport.systemPrompt.contains(#"{"type":"setColorTemperature","kelvin":4000,"brightness":60}"#))
        #expect(AIProviderSupport.systemPrompt.contains("For Hive devices, never include brightness in setColorTemperature"))
    }

    @Test func openAICompatibleProviderUsesExpectedShapeAndParsesJSONResponse() async throws {
        let proposalJSON = try JSONValue.object([
            "summary": .string("Turn it off"),
            "commands": .array([])
        ]).encodedString()
        let http = ScriptedHTTPClient { request in
            #expect(request.url.absoluteString == "https://api.openai.com/v1/chat/completions")
            #expect(request.headers["authorization"] == "Bearer synthetic-key")
            let body = try #require(request.body)
            let json = try JSONValue.decode(data: body)
            #expect(json["model"]?.stringValue == "synthetic-model")
            #expect(json["response_format"]?["type"]?.stringValue == "json_object")
            let content = try #require(json["messages"]?.arrayValue?.last?["content"]?.stringValue)
            #expect(content.contains("turn off"))
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(try JSONValue.object([
                "choices": .array([.object(["message": .object(["content": .string(proposalJSON)])])])
            ]).encodedString().utf8))
        }
        let provider = OpenAICompatibleAIProvider(model: "synthetic-model", apiKey: "synthetic-key", httpClient: http)
        let proposal = try await provider.proposeCommands(prompt: "turn off", snapshot: AIHomeSnapshot(generatedAt: Date(), homes: [], rooms: [], devices: [], adapterHealth: []))
        #expect(proposal.summary == "Turn it off")
    }


    @Test func providersRejectPlainHTTPBeforeSendingCredentialsOrSnapshot() async throws {
        let snapshot = AIHomeSnapshot(generatedAt: Date(), homes: [], rooms: [], devices: [], adapterHealth: [])
        let openAI = OpenAICompatibleAIProvider(endpoint: try #require(URL(string: "http://insecure.example/v1/chat/completions")), model: "synthetic", apiKey: "secret", httpClient: ScriptedHTTPClient { _ in
            Issue.record("Plain-HTTP OpenAI request should not be sent")
            return HTTPResponse(statusCode: 200, headers: [:], body: Data())
        })
        do {
            _ = try await openAI.proposeCommands(prompt: "status", snapshot: snapshot)
            Issue.record("Expected OpenAI HTTP endpoint rejection")
        } catch let error as AIProviderError {
            #expect(error == .invalidResponse("AI provider endpoint must use HTTPS"))
        }

        let anthropic = AnthropicAIProvider(endpoint: try #require(URL(string: "http://insecure.example/v1/messages")), model: "synthetic", apiKey: "secret", httpClient: ScriptedHTTPClient { _ in
            Issue.record("Plain-HTTP Anthropic request should not be sent")
            return HTTPResponse(statusCode: 200, headers: [:], body: Data())
        })
        do {
            _ = try await anthropic.proposeCommands(prompt: "status", snapshot: snapshot)
            Issue.record("Expected Anthropic HTTP endpoint rejection")
        } catch let error as AIProviderError {
            #expect(error == .invalidResponse("AI provider endpoint must use HTTPS"))
        }
    }

    @Test func anthropicProviderUsesExpectedHeadersAndParsesTextContent() async throws {
        let proposalJSON = try JSONValue.object([
            "summary": .string("No changes"),
            "commands": .array([])
        ]).encodedString()
        let http = ScriptedHTTPClient { request in
            #expect(request.headers["x-api-key"] == "synthetic-anthropic-key")
            #expect(request.headers["anthropic-version"] == "2023-06-01")
            let body = try #require(request.body)
            let json = try JSONValue.decode(data: body)
            #expect(json["model"]?.stringValue == "claude-synthetic")
            #expect(json["system"]?.stringValue?.contains("HOMEos") == true)
            return HTTPResponse(statusCode: 200, headers: [:], body: Data(try JSONValue.object([
                "content": .array([.object(["type": .string("text"), "text": .string(proposalJSON)])])
            ]).encodedString().utf8))
        }
        let provider = AnthropicAIProvider(model: "claude-synthetic", apiKey: "synthetic-anthropic-key", httpClient: http)
        let proposal = try await provider.proposeCommands(prompt: "status", snapshot: AIHomeSnapshot(generatedAt: Date(), homes: [], rooms: [], devices: [], adapterHealth: []))
        #expect(proposal.summary == "No changes")
    }
}
