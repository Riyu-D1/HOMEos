import Foundation
import Testing
@testable import HomeCore
@testable import HomeCoreCLI

final class CLIRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var lines: [String] = []
    private var inputValues: [String]
    private(set) var prompts: [(String, Bool)] = []

    init(inputs: [String] = []) {
        inputValues = inputs
    }

    var output: String {
        lock.lock()
        defer { lock.unlock() }
        return lines.joined(separator: "\n")
    }

    func write(_ line: String) {
        lock.lock()
        lines.append(line)
        lock.unlock()
    }

    func read(_ prompt: String, sensitive: Bool) -> String? {
        lock.lock()
        prompts.append((prompt, sensitive))
        defer { lock.unlock() }
        return inputValues.isEmpty ? nil : inputValues.removeFirst()
    }
}

actor FakeCLIAdapter: IntegrationAdapter, InteractiveAuthenticatingAdapter {
    let integrationID: IntegrationID
    let kind: IntegrationKind
    private let events = AdapterEventBroadcaster()
    private let health = AdapterHealthBroadcaster(initial: .notConfigured)
    private let devices: [Device]
    private var started = false
    var isStarted: Bool { started }
    var healthSnapshot: AdapterHealth { health.health() }
    private(set) var startCount = 0
    private(set) var executedCommands: [DeviceCommand] = []
    private(set) var capturedUsername: String?
    private(set) var capturedPassword: String?
    private(set) var capturedRefreshToken: String?
    private(set) var capturedOneTimeCode: String?
    private let heatingScheduleFixture: HiveWeeklySchedule?
    private let hotWaterScheduleFixture: HiveWeeklySchedule?
    private let holidayModeFixture: HiveHolidayMode?
    private let automationSnapshotFixture: DeviceAutomationSnapshot?
    private(set) var replacedHeatingSchedules: [HiveWeeklySchedule] = []
    private(set) var replacedHotWaterSchedules: [HiveWeeklySchedule] = []
    var initialContinuation: AuthenticationContinuation

    init(
        kind: IntegrationKind,
        devices: [Device],
        initialContinuation: AuthenticationContinuation = .authenticated,
        heatingSchedule: HiveWeeklySchedule? = nil,
        hotWaterSchedule: HiveWeeklySchedule? = nil,
        holidayMode: HiveHolidayMode? = nil,
        automationSnapshot: DeviceAutomationSnapshot? = nil
    ) {
        self.kind = kind
        integrationID = IntegrationID(rawValue: "\(kind.rawValue).test")
        self.devices = devices
        self.initialContinuation = initialContinuation
        heatingScheduleFixture = heatingSchedule
        hotWaterScheduleFixture = hotWaterSchedule
        holidayModeFixture = holidayMode
        automationSnapshotFixture = automationSnapshot
    }

    func start() async throws {
        started = true
        startCount += 1
    }

    func stop() async {
        started = false
    }

    func discoverDevices() async throws -> [Device] {
        devices
    }

    func refreshAll() async throws {}

    func refresh(deviceID: DeviceID) async throws {}

    func execute(_ command: DeviceCommand, on deviceID: DeviceID) async throws -> CommandResult {
        executedCommands.append(command)
        return CommandResult(deviceID: deviceID, command: command, status: .completed, refreshPerformed: true)
    }

    nonisolated func eventStream() -> AsyncStream<AdapterEvent> {
        events.stream()
    }

    nonisolated func healthStream() -> AsyncStream<AdapterHealth> {
        health.stream()
    }

    func beginAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        switch input {
        case .usernamePassword(let username, let password):
            capturedUsername = username
            capturedPassword = password
        case .refreshToken(let token):
            capturedRefreshToken = token
        default:
            break
        }
        return initialContinuation
    }

    func continueAuthentication(_ input: AuthenticationInput) async throws -> AuthenticationContinuation {
        guard case .oneTimeCode(let code) = input else { return .failed(message: "Expected a verification code") }
        capturedOneTimeCode = code
        return .authenticated
    }

    func cancelAuthentication() async {}

    func refreshScheduleData() async throws -> [Device] {
        devices
    }

    func heatingSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule {
        guard let heatingScheduleFixture else { throw HomeCoreError.unsupported("No heating schedule fixture") }
        return heatingScheduleFixture
    }

    func hotWaterSchedule(deviceID: DeviceID) async throws -> HiveWeeklySchedule {
        guard let hotWaterScheduleFixture else { throw HomeCoreError.unsupported("No hot-water schedule fixture") }
        return hotWaterScheduleFixture
    }

    func replaceHeatingSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device {
        replacedHeatingSchedules.append(schedule)
        guard let device = devices.first(where: { $0.id == deviceID }) else {
            throw HomeCoreError.deviceUnavailable("Unknown fake device")
        }
        return device
    }

    func replaceHotWaterSchedule(deviceID: DeviceID, with schedule: HiveWeeklySchedule) async throws -> Device {
        replacedHotWaterSchedules.append(schedule)
        guard let device = devices.first(where: { $0.id == deviceID }) else {
            throw HomeCoreError.deviceUnavailable("Unknown fake device")
        }
        return device
    }

    func holidayMode() async throws -> HiveHolidayMode {
        guard let holidayModeFixture else { throw HomeCoreError.unsupported("No holiday-mode fixture") }
        return holidayModeFixture
    }

    func scheduleHolidayMode(startsAt: Date, endsAt: Date, temperatureCelsius: Double) async throws {
        throw HomeCoreError.unsupported("The CLI test adapter does not write holiday mode")
    }

    func cancelHolidayMode() async throws {
        throw HomeCoreError.unsupported("The CLI test adapter does not write holiday mode")
    }
}

extension FakeCLIAdapter: HiveSchedulingAdapter, HiveHolidayModeAdapter {}

extension FakeCLIAdapter: DeviceAutomationControllingAdapter {
    func automationSnapshot(deviceID: DeviceID) async throws -> DeviceAutomationSnapshot {
        guard let automationSnapshotFixture else { throw HomeCoreError.unsupported("No automation fixture") }
        return automationSnapshotFixture
    }

    func addScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws -> DeviceScheduleRule {
        throw HomeCoreError.unsupported("Schedule writes are not implemented by the CLI fixture")
    }

    func editScheduleRule(_ rule: DeviceScheduleRule, deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Schedule writes are not implemented by the CLI fixture")
    }

    func removeScheduleRules(ids: [String], deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Schedule writes are not implemented by the CLI fixture")
    }

    func removeAllScheduleRules(deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Schedule writes are not implemented by the CLI fixture")
    }

    func setScheduleEnabled(_ enabled: Bool, deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Schedule writes are not implemented by the CLI fixture")
    }

    func addCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule {
        throw HomeCoreError.unsupported("Timer writes are not implemented by the CLI fixture")
    }

    func editCountdownTimer(_ rule: DeviceCountdownRule, deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Timer writes are not implemented by the CLI fixture")
    }

    func removeCountdownTimers(ids: [String], deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Timer writes are not implemented by the CLI fixture")
    }

    func removeAllCountdownTimers(deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Timer writes are not implemented by the CLI fixture")
    }

    func replaceCountdownTimer(delaySeconds: Int, desiredStates: [String: JSONValue], deviceID: DeviceID) async throws -> DeviceCountdownRule {
        throw HomeCoreError.unsupported("Timer writes are not implemented by the CLI fixture")
    }

    func addAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws -> DeviceAwayModeRule {
        throw HomeCoreError.unsupported("Away-mode writes are not implemented by the CLI fixture")
    }

    func editAwayModeRule(_ rule: DeviceAwayModeRule, deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Away-mode writes are not implemented by the CLI fixture")
    }

    func removeAwayModeRules(ids: [String], deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Away-mode writes are not implemented by the CLI fixture")
    }

    func removeAllAwayModeRules(deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Away-mode writes are not implemented by the CLI fixture")
    }

    func setAwayModeEnabled(_ enabled: Bool, deviceID: DeviceID) async throws {
        throw HomeCoreError.unsupported("Away-mode writes are not implemented by the CLI fixture")
    }
}

struct HomeCoreCLITests {
    private func fixtureDevice(capabilities: [Capability] = [.power(PowerCapability())]) -> Device {
        Device(
            id: DeviceID(integrationID: "tapo.test", nativeID: "plug-1"),
            integrationID: "tapo.test",
            nativeID: "plug-1",
            name: "Kitchen Plug",
            capabilities: capabilities,
            connectivity: .online
        )
    }


    private func weeklyHeatingSchedule(targetCelsius: Double = 20) throws -> HiveWeeklySchedule {
        let slots = [
            HiveScheduleSlot(startMinute: 300, value: .heating(targetCelsius: targetCelsius)),
            HiveScheduleSlot(startMinute: 960, value: .heating(targetCelsius: targetCelsius))
        ]
        return try HiveWeeklySchedule(
            kind: .heating,
            timeZoneIdentifier: "Europe/London",
            days: Dictionary(uniqueKeysWithValues: HiveScheduleDay.allCases.map { ($0, slots) })
        )
    }

    private func cli(adapter: FakeCLIAdapter, recorder: CLIRecorder) -> HomeCoreCLI {
        HomeCoreCLI(
            credentialStore: InMemoryCredentialStore(),
            adapterFactory: { _, _ in adapter },
            io: CLIIO(write: { recorder.write($0) }, read: { recorder.read($0, sensitive: $1) })
        )
    }


    @Test func liveFactoryCreatesOnlySupportedNativeAdapters() throws {
        let store = InMemoryCredentialStore()
        #expect(try HomeCoreCLI.liveAdapterFactory(.tapo, store) is TapoAdapter)
        #expect(try HomeCoreCLI.liveAdapterFactory(.hive, store) is HiveAdapter)
        #expect(try HomeCoreCLI.liveAdapterFactory(.ring, store) is RingAdapter)
    }

    @Test func commandParsingCoversCapabilityCommandsAndRejectsBadInput() throws {
        #expect(try HomeCoreCLI.command(from: ["power", "on"]) == .setPower(true))
        #expect(try HomeCoreCLI.command(from: ["brightness", "55"]) == .setBrightness(percent: 55))
        #expect(try HomeCoreCLI.command(from: ["color-hsv", "120", "80", "40"]) == .setColorHSV(hue: 120, saturation: 80, brightness: 40))
        #expect(try HomeCoreCLI.command(from: ["color-temperature", "3000"]) == .setColorTemperature(kelvin: 3000, brightness: nil))
        #expect(try HomeCoreCLI.command(from: ["light-effect", "rainbow"]) == .setLightEffect(effectID: "rainbow"))
        #expect(try HomeCoreCLI.command(from: ["clear-light-effect"]) == .clearLightEffect)
        #expect(try HomeCoreCLI.command(from: ["thermostat-setpoint", "21.5"]) == .setThermostatSetpoint(celsius: 21.5))
        #expect(try HomeCoreCLI.command(from: ["thermostat-mode", "manual"]) == .setThermostatMode(.manual))
        #expect(try HomeCoreCLI.command(from: ["thermostat-mode", "heat"]) == .setThermostatMode(.heat))
        #expect(try HomeCoreCLI.command(from: ["heating-boost", "30", "22"]) == .startHeatingBoost(minutes: 30, targetCelsius: 22))
        #expect(try HomeCoreCLI.command(from: ["stop-heating-boost"]) == .stopHeatingBoost)
        #expect(try HomeCoreCLI.command(from: ["heat-on-demand", "on"]) == .setHeatOnDemand(true))
        #expect(try HomeCoreCLI.command(from: ["hot-water-mode", "manual"]) == .setHotWaterMode(.manual))
        #expect(try HomeCoreCLI.command(from: ["hot-water-boost", "45"]) == .startHotWaterBoost(minutes: 45))
        #expect(try HomeCoreCLI.command(from: ["stop-hot-water-boost"]) == .stopHotWaterBoost)
        #expect(try HomeCoreCLI.command(from: ["camera-light", "off"]) == .setCameraLight(false))
        #expect(try HomeCoreCLI.command(from: ["siren", "on"]) == .setSiren(true))
        #expect(throws: CLIError.self) {
            try HomeCoreCLI.command(from: ["brightness", "not-a-number"])
        }
        #expect(throws: CLIError.self) {
            try HomeCoreCLI.command(from: ["unknown"])
        }
    }

    @Test func listStartsAdapterAndPrintsStableDeviceRows() async {
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [fixtureDevice()])
        let recorder = CLIRecorder()
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["list", "tapo"])
        #expect(code == 0)
        #expect(await adapter.startCount == 1)
        #expect(recorder.output.contains("tapo.test:plug-1\tKitchen Plug\tonline\tpower"))
    }

    @Test func listCanEmitJSONDevices() async throws {
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [fixtureDevice()])
        let recorder = CLIRecorder()
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["list", "tapo", "--json"])
        #expect(code == 0)
        let decoded = try JSONDecoder().decode([Device].self, from: Data(recorder.output.utf8))
        #expect(decoded.first?.name == "Kitchen Plug")
    }

    @Test func controlMatchesDeviceAndExecutesValidatedCommand() async {
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [fixtureDevice()])
        let recorder = CLIRecorder()
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["control", "tapo", "Kitchen Plug", "power", "on"])
        #expect(code == 0)
        #expect(await adapter.executedCommands == [.setPower(true)])
        #expect(recorder.output.contains("completed"))
    }

    @Test func sensitiveCommandsRequireYesBeforeExecution() async {
        let adapter = FakeCLIAdapter(kind: .ring, devices: [fixtureDevice(capabilities: [.siren(SirenCapability())])])
        let recorder = CLIRecorder()
        let cli = cli(adapter: adapter, recorder: recorder)

        let rejectedCode = await cli.run(arguments: ["control", "ring", "Kitchen Plug", "siren", "on"])
        #expect(rejectedCode == 2)
        #expect(await adapter.executedCommands.isEmpty)
        #expect(recorder.output.contains("requires --yes"))

        let acceptedCode = await cli.run(arguments: ["control", "ring", "Kitchen Plug", "siren", "on", "--yes"])
        #expect(acceptedCode == 0)
        #expect(await adapter.executedCommands == [.setSiren(true)])
    }



    @Test func hiveSchedulePrintsCanonicalJSON() async throws {
        let schedule = try weeklyHeatingSchedule(targetCelsius: 21.5)
        let device = fixtureDevice(capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 32))])
        let adapter = FakeCLIAdapter(kind: .hive, devices: [device], heatingSchedule: schedule)
        let recorder = CLIRecorder()

        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["schedule", "hive", "Kitchen Plug", "--json"])

        #expect(code == 0)
        let decoded = try JSONDecoder().decode(HiveWeeklySchedule.self, from: Data(recorder.output.utf8))
        #expect(decoded == schedule)
    }

    @Test func hiveScheduleWriteReadsJSONFileAndRequiresYes() async throws {
        let schedule = try weeklyHeatingSchedule(targetCelsius: 21)
        let device = fixtureDevice(capabilities: [.thermostat(ThermostatCapability(minimumCelsius: 5, maximumCelsius: 32))])
        let adapter = FakeCLIAdapter(kind: .hive, devices: [device], heatingSchedule: schedule)
        let recorder = CLIRecorder()
        let cli = cli(adapter: adapter, recorder: recorder)
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent("homecore-schedule-\(UUID().uuidString).json")
        try JSONEncoder().encode(schedule).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }

        let rejectedCode = await cli.run(arguments: ["schedule", "hive", "Kitchen Plug", "--set-file", fileURL.path])
        #expect(rejectedCode == 2)
        #expect(await adapter.replacedHeatingSchedules.isEmpty)

        let acceptedCode = await cli.run(arguments: ["schedule", "hive", "Kitchen Plug", "--set-file", fileURL.path, "--yes"])
        #expect(acceptedCode == 0)
        #expect(await adapter.replacedHeatingSchedules == [schedule])
        #expect(recorder.output.contains("completed"))
    }

    @Test func hiveHolidayReadPrintsTruthfulTextState() async throws {
        let mode = try HiveHolidayMode.scheduled(
            startsAt: Date(timeIntervalSince1970: 1_783_006_500),
            endsAt: Date(timeIntervalSince1970: 1_783_296_000),
            temperatureCelsius: 12
        )
        let adapter = FakeCLIAdapter(kind: .hive, devices: [], holidayMode: mode)
        let recorder = CLIRecorder()

        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["holiday", "hive"])

        #expect(code == 0)
        #expect(await adapter.startCount == 1)
        #expect(recorder.output.contains("status=scheduled"))
        #expect(recorder.output.contains("enabled=true"))
        #expect(recorder.output.contains("active=false"))
        #expect(recorder.output.contains("temperature=12C"))
        #expect(!recorder.output.contains("start=unknown"))
    }

    @Test func hiveHolidayReadCanEmitCanonicalJSON() async throws {
        let mode = try HiveHolidayMode.scheduled(
            startsAt: Date(timeIntervalSince1970: 1_783_006_500.123),
            endsAt: Date(timeIntervalSince1970: 1_783_296_000.456),
            temperatureCelsius: 12.5
        )
        let adapter = FakeCLIAdapter(kind: .hive, devices: [], holidayMode: mode)
        let recorder = CLIRecorder()

        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["holiday", "hive", "--json"])

        #expect(code == 0)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { valueDecoder in
            let container = try valueDecoder.singleValueContainer()
            let text = try container.decode(String.self)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: text) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid fractional ISO-8601 date")
            }
            return date
        }
        let decoded = try decoder.decode(HiveHolidayMode.self, from: Data(recorder.output.utf8))
        #expect(decoded.enabled == mode.enabled)
        #expect(decoded.active == mode.active)
        #expect(decoded.temperatureCelsius == mode.temperatureCelsius)
        #expect(abs((decoded.startsAt ?? .distantPast).timeIntervalSince1970 - (mode.startsAt ?? .distantPast).timeIntervalSince1970) < 0.0005)
        #expect(abs((decoded.endsAt ?? .distantPast).timeIntervalSince1970 - (mode.endsAt ?? .distantPast).timeIntervalSince1970) < 0.0005)
    }

    @Test func tapoAutomationPrintsHumanReadableRuleSummary() async {
        let snapshot = DeviceAutomationSnapshot(
            schedule: DeviceScheduleRuleList(isEnabled: true, maximumRules: 32, rules: [
                DeviceScheduleRule(
                    id: "S1",
                    isEnabled: true,
                    time: .clock(hour: 7, minute: 30),
                    repeatDays: .weekdays,
                    desiredStates: ["on": .bool(true), "brightness": .number(80)]
                )
            ]),
            countdown: DeviceCountdownRuleList(isEnabled: false, maximumRules: 1, rules: []),
            awayMode: DeviceAwayModeRuleList(isEnabled: false, maximumRules: 1, rules: [
                DeviceAwayModeRule(
                    id: "A1",
                    isEnabled: false,
                    startTime: .sunset(offsetMinutes: -15),
                    endTime: .clock(hour: 23, minute: 0),
                    repeatDays: .everyDay,
                    frequency: 5
                )
            ])
        )
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [fixtureDevice()], automationSnapshot: snapshot)
        let recorder = CLIRecorder()

        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["automation", "tapo", "Kitchen Plug"])

        #expect(code == 0)
        #expect(recorder.output.contains("schedule\tenabled=true\tmax=32\trules=1"))
        #expect(recorder.output.contains("S1\tenabled\t07:30\tweekdays\tstates=brightness=80,on=true"))
        #expect(recorder.output.contains("timer\tenabled=false\tmax=1\trules=0"))
        #expect(recorder.output.contains("A1\tdisabled\tsunset-15m to 23:00\tdaily\tfrequency=5"))
    }

    @Test func tapoAutomationCanEmitCanonicalJSON() async throws {
        let snapshot = DeviceAutomationSnapshot(
            schedule: DeviceScheduleRuleList(isEnabled: true, maximumRules: 32, rules: [
                DeviceScheduleRule(id: "S1", time: .clock(hour: 7, minute: 30), repeatDays: .everyDay, desiredStates: ["on": .bool(true)])
            ])
        )
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [fixtureDevice()], automationSnapshot: snapshot)
        let recorder = CLIRecorder()

        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["automation", "tapo", "Kitchen Plug", "--json"])

        #expect(code == 0)
        let decoded = try JSONDecoder().decode(DeviceAutomationSnapshot.self, from: Data(recorder.output.utf8))
        #expect(decoded == snapshot)
    }

    @Test func controlRejectsDuplicateDeviceNamesInsteadOfChoosingOne() async {
        let first = fixtureDevice()
        var second = fixtureDevice()
        second.id = DeviceID(integrationID: "tapo.test", nativeID: "plug-2")
        second.nativeID = "plug-2"
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [first, second])
        let recorder = CLIRecorder()
        let cli = cli(adapter: adapter, recorder: recorder)
        let code = await cli.run(arguments: ["control", "tapo", "Kitchen Plug", "power", "on"])
        #expect(code == 2)
        #expect(await adapter.executedCommands.isEmpty)
        #expect(recorder.output.contains("More than one device matched"))

        let byID = await cli.run(arguments: ["control", "tapo", "tapo.test:plug-2", "power", "on"])
        #expect(byID == 0)
        #expect(await adapter.executedCommands == [.setPower(true)])
    }

    @Test func controlValidatesCapabilityBeforeAdapterExecution() async {
        let adapter = FakeCLIAdapter(kind: .tapo, devices: [fixtureDevice()])
        let recorder = CLIRecorder()
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["control", "tapo", "Kitchen Plug", "brightness", "50"])
        #expect(code == 2)
        #expect(await adapter.executedCommands.isEmpty)
        #expect(recorder.output.contains("does not support capability brightness"))
    }

    @Test func loginPromptsInteractivelyAndContinuesOneTimeCodeFlow() async {
        let adapter = FakeCLIAdapter(kind: .ring, devices: [], initialContinuation: .needsOneTimeCode(prompt: "Enter verification code"))
        let recorder = CLIRecorder(inputs: ["fixture-user", "fixture-password", "123456"])
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["login", "ring"])
        #expect(code == 0)
        #expect(await adapter.capturedUsername == "fixture-user")
        #expect(await adapter.capturedPassword == "fixture-password")
        #expect(await adapter.capturedOneTimeCode == "123456")
        #expect(!recorder.output.contains("fixture-password"))
        #expect(!recorder.output.contains("123456"))
    }

    @Test func ringLoginAcceptsRefreshTokenWithoutUsernamePasswordPrompts() async {
        let adapter = FakeCLIAdapter(kind: .ring, devices: [])
        let recorder = CLIRecorder(inputs: ["fixture-token"])
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["login", "ring", "--refresh-token"])
        #expect(code == 0)
        #expect(await adapter.capturedRefreshToken == "fixture-token")
        #expect(recorder.prompts.count == 1)
        #expect(recorder.prompts.first?.1 == true)
        #expect(!recorder.output.contains("fixture-token"))
    }

    @Test func loginRejectsSecretsSuppliedAsProcessArguments() async {
        let adapter = FakeCLIAdapter(kind: .ring, devices: [])
        let recorder = CLIRecorder()
        let cli = cli(adapter: adapter, recorder: recorder)

        let passwordCode = await cli.run(arguments: ["login", "ring", "--password=fixture-password"])
        #expect(passwordCode == 2)
        #expect(await adapter.capturedPassword == nil)
        #expect(recorder.output.contains("Do not pass passwords"))

        let tokenCode = await cli.run(arguments: ["login", "ring", "--refresh-token=fixture-token"])
        #expect(tokenCode == 2)
        #expect(await adapter.capturedRefreshToken == nil)
        #expect(recorder.output.contains("Do not pass refresh tokens"))
    }

    @Test func loginRejectsSpaceSeparatedRefreshTokenArgument() async {
        let adapter = FakeCLIAdapter(kind: .ring, devices: [])
        let recorder = CLIRecorder(inputs: ["prompted-token"])
        let code = await cli(adapter: adapter, recorder: recorder).run(arguments: ["login", "ring", "--refresh-token", "fixture-token"])
        #expect(code == 2)
        #expect(await adapter.capturedRefreshToken == nil)
        #expect(recorder.prompts.isEmpty)
        #expect(recorder.output.contains("Unexpected or missing argument"))
    }
}
