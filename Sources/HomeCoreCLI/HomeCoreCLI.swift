import Foundation
#if canImport(Darwin)
import Darwin
#endif
import HomeCore

public struct CLIIO: Sendable {
    public var write: @Sendable (String) -> Void
    public var read: @Sendable (String, Bool) -> String?

    public init(write: @escaping @Sendable (String) -> Void, read: @escaping @Sendable (String, Bool) -> String?) {
        self.write = write
        self.read = read
    }

    public static func live() -> CLIIO {
        CLIIO(
            write: { print($0) },
            read: { prompt, sensitive in
                #if canImport(Darwin)
                if sensitive {
                    return hiddenPrompt(prompt)
                }
                #endif
                FileHandle.standardOutput.write(Data(prompt.utf8))
                return readLine(strippingNewline: true)
            }
        )
    }
}

#if canImport(Darwin)
private func hiddenPrompt(_ prompt: String) -> String? {
    guard let terminal = fopen("/dev/tty", "r+") else { return nil }
    defer { fclose(terminal) }
    let descriptor = fileno(terminal)
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: false)

    var original = termios()
    guard tcgetattr(descriptor, &original) == 0 else { return nil }
    var noEcho = original
    noEcho.c_lflag = original.c_lflag & ~tcflag_t(ECHO)
    guard tcsetattr(descriptor, TCSAFLUSH, &noEcho) == 0 else { return nil }
    defer { tcsetattr(descriptor, TCSAFLUSH, &original) }

    handle.write(Data(prompt.utf8))
    var bytes = Data()
    while true {
        let chunk = handle.readData(ofLength: 1)
        guard let byte = chunk.first else { break }
        if byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r") { break }
        bytes.append(byte)
    }
    handle.write(Data("\n".utf8))
    return String(decoding: bytes, as: UTF8.self)
}
#endif

public enum CLIError: Error, Equatable, Sendable, CustomStringConvertible {
    case usage(String)
    case unsupportedIntegration(String)
    case authenticationFailed(String)
    case deviceNotFound(String)
    case ambiguousDevice(String)
    case confirmationRequired

    public var description: String {
        switch self {
        case .usage(let message), .authenticationFailed(let message): return message
        case .unsupportedIntegration(let name): return "Unsupported integration \(name). Use tapo, hive or ring."
        case .deviceNotFound(let query): return "No device matched \(query)"
        case .ambiguousDevice(let query): return "More than one device matched \(query); use the full device ID"
        case .confirmationRequired: return "Sensitive command requires --yes"
        }
    }
}

public struct ParsedArguments: Equatable, Sendable {
    public var positional: [String] = []
    public var options: [String: String] = [:]
    public var flags: Set<String> = []

    public init(arguments: [String]) throws {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            guard argument.hasPrefix("--") else {
                positional.append(argument)
                index += 1
                continue
            }
            let option = String(argument.dropFirst(2))
            if option == "yes" || option == "json" || option == "help" || option == "refresh-token" {
                flags.insert(option)
                index += 1
                continue
            }
            if let separator = option.firstIndex(of: "=") {
                options[String(option[..<separator])] = String(option[option.index(after: separator)...])
                index += 1
                continue
            }
            guard index + 1 < arguments.count, !arguments[index + 1].hasPrefix("--") else {
                throw CLIError.usage("Missing value for --\(option)")
            }
            options[option] = arguments[index + 1]
            index += 2
        }
    }
}

public struct HomeCoreCLI: Sendable {
    public typealias AdapterFactory = @Sendable (IntegrationKind, any CredentialStore) throws -> any IntegrationAdapter

    private let credentialStore: any CredentialStore
    private let adapterFactory: AdapterFactory
    private let io: CLIIO

    public init(
        credentialStore: (any CredentialStore)? = nil,
        adapterFactory: AdapterFactory? = nil,
        io: CLIIO = .live()
    ) {
        self.credentialStore = credentialStore ?? Self.defaultCredentialStore()
        self.adapterFactory = adapterFactory ?? Self.liveAdapterFactory
        self.io = io
    }

    public static func defaultCredentialStore() -> any CredentialStore {
        #if canImport(Security)
        return KeychainCredentialStore()
        #else
        return InMemoryCredentialStore()
        #endif
    }

    public static let liveAdapterFactory: AdapterFactory = { kind, credentialStore in
        let instance = IntegrationAdapterFactory.makeInstance(kind: kind)
        return try IntegrationAdapterFactory.makeAdapter(for: instance, credentialStore: credentialStore, httpClient: captureAwareHTTPClient())
    }

    static func captureAwareHTTPClient() throws -> any HTTPClient {
        guard let path = ProcessInfo.processInfo.environment["HOMECORE_CAPTURE_DIR"], !path.isEmpty else {
            return URLSessionHTTPClient()
        }
        return try SanitizedRecordingHTTPClient(directoryURL: URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true))
    }

    public func run(arguments: [String]) async -> Int {
        do {
            let parsed = try ParsedArguments(arguments: arguments)
            guard let command = parsed.positional.first, !parsed.flags.contains("help") else {
                io.write(Self.usage)
                return 0
            }
            switch command {
            case "login":
                try requireExactPositionals(parsed, count: 2)
                return try await login(kind: try integrationKind(parsed.positional[1]), parsed: parsed)
            case "list":
                try requireExactPositionals(parsed, count: 2)
                return try await list(kind: try integrationKind(parsed.positional[1]), json: parsed.flags.contains("json"))
            case "control":
                guard parsed.positional.count >= 4 else { throw CLIError.usage("control requires integration, device and command") }
                return try await control(kind: try integrationKind(parsed.positional[1]), deviceQuery: parsed.positional[2], commandWords: Array(parsed.positional.dropFirst(3)), assumeYes: parsed.flags.contains("yes"))
            case "schedule":
                try requireExactPositionals(parsed, count: 3)
                return try await schedule(kind: try integrationKind(parsed.positional[1]), deviceQuery: parsed.positional[2], parsed: parsed)
            case "holiday":
                try requireExactPositionals(parsed, count: 2)
                return try await holiday(kind: try integrationKind(parsed.positional[1]), json: parsed.flags.contains("json"))
            case "automation":
                try requireExactPositionals(parsed, count: 3)
                return try await automation(kind: try integrationKind(parsed.positional[1]), deviceQuery: parsed.positional[2], json: parsed.flags.contains("json"))
            case "help":
                io.write(Self.usage)
                return 0
            default:
                io.write("Error: unknown command \(command)\n\n\(Self.usage)")
                return 2
            }
        } catch {
            io.write("Error: \(error)")
            return error is CLIError || error is CommandValidationError ? 2 : 1
        }
    }

    private func login(kind: IntegrationKind, parsed: ParsedArguments) async throws -> Int {
        let adapter = try makeAdapter(kind)
        guard let authenticating = adapter as? any InteractiveAuthenticatingAdapter else {
            throw CLIError.unsupportedIntegration(kind.rawValue)
        }

        if parsed.options["refresh-token"] != nil {
            throw CLIError.usage("Do not pass refresh tokens as process arguments; use --refresh-token without a value and enter it at the hidden prompt")
        }
        if parsed.options["password"] != nil {
            throw CLIError.usage("Do not pass passwords as process arguments; omit --password and enter it at the hidden prompt")
        }

        var continuation: AuthenticationContinuation
        if parsed.flags.contains("refresh-token") {
            guard kind == .ring else { throw CLIError.usage("--refresh-token is only supported for ring") }
            let refreshToken = try requireInput("Refresh token: ", sensitive: true)
            continuation = try await authenticating.beginAuthentication(.refreshToken(refreshToken))
        } else {
            let username: String
            if let configuredUsername = parsed.options["username"] {
                username = configuredUsername
            } else {
                username = try requireInput("Username: ", sensitive: false)
            }
            let password = try requireInput("Password: ", sensitive: true)
            continuation = try await authenticating.beginAuthentication(.usernamePassword(username: username, password: password))
        }

        for _ in 0..<4 {
            switch continuation {
            case .authenticated:
                try await adapter.start()
                io.write("Authenticated \(kind.rawValue); credentials are stored in the credential store, not in the repository.")
                return 0
            case .needsOneTimeCode(let prompt):
                let code = try requireInput("\(prompt): ", sensitive: true)
                continuation = try await authenticating.continueAuthentication(.oneTimeCode(code))
            case .needsPassword(let prompt):
                throw CLIError.authenticationFailed(prompt)
            case .failed(let message):
                throw CLIError.authenticationFailed(message)
            }
        }
        throw CLIError.authenticationFailed("Too many verification attempts")
    }

    private func list(kind: IntegrationKind, json: Bool) async throws -> Int {
        let adapter = try makeAdapter(kind)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            io.write(String(decoding: try encoder.encode(devices), as: UTF8.self))
        } else {
            for device in devices.sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
                let capabilities = device.capabilities.map { $0.kind.rawValue }.sorted().joined(separator: ",")
                io.write("\(device.id.rawValue)\t\(device.name)\t\(device.connectivity.rawValue)\t\(capabilities)")
            }
        }
        return 0
    }

    private func control(kind: IntegrationKind, deviceQuery: String, commandWords: [String], assumeYes: Bool) async throws -> Int {
        let command = try Self.command(from: commandWords)
        guard command.sensitivity != .sensitive || assumeYes else {
            throw CLIError.confirmationRequired
        }
        let adapter = try makeAdapter(kind)
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        guard let device = try matchDevice(devices, query: deviceQuery) else {
            throw CLIError.deviceNotFound(deviceQuery)
        }
        try device.validate(command)
        let result = try await adapter.execute(command, on: device.id)
        io.write("\(result.status.rawValue)\trefresh=\(result.refreshPerformed)\(result.message.map { "\t\($0)" } ?? "")")
        return result.status == .rejected ? 1 : 0
    }

    private func schedule(kind: IntegrationKind, deviceQuery: String, parsed: ParsedArguments) async throws -> Int {
        guard kind == .hive else { throw CLIError.usage("schedule is currently supported only for hive") }
        let adapter = try makeAdapter(kind)
        guard let hiveAdapter = adapter as? any HiveSchedulingAdapter else {
            throw CLIError.unsupportedIntegration(kind.rawValue)
        }
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        guard let device = try matchDevice(devices, query: deviceQuery) else {
            throw CLIError.deviceNotFound(deviceQuery)
        }

        if let filePath = parsed.options["set-file"] {
            guard parsed.flags.contains("yes") else { throw CLIError.confirmationRequired }
            let expandedPath = (filePath as NSString).expandingTildeInPath
            let data = try Data(contentsOf: URL(fileURLWithPath: expandedPath))
            let replacement = try JSONDecoder().decode(HiveWeeklySchedule.self, from: data)
            switch replacement.kind {
            case .heating:
                try await hiveAdapter.replaceHeatingSchedule(deviceID: device.id, with: replacement)
            case .hotWater:
                try await hiveAdapter.replaceHotWaterSchedule(deviceID: device.id, with: replacement)
            }
            io.write("completed\trefresh=true")
            return 0
        }

        let schedule: HiveWeeklySchedule
        if device.supports(.thermostat) {
            schedule = try await hiveAdapter.heatingSchedule(deviceID: device.id)
        } else if device.supports(.hotWater) {
            schedule = try await hiveAdapter.hotWaterSchedule(deviceID: device.id)
        } else {
            throw HomeCoreError.unsupported("Hive device \(device.id.rawValue) does not expose a heating or hot-water schedule")
        }

        if parsed.flags.contains("json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            io.write(String(decoding: try encoder.encode(schedule), as: UTF8.self))
        } else {
            io.write("\(schedule.kind.rawValue)\ttimezone=\(schedule.timeZoneIdentifier)")
            for day in HiveScheduleDay.allCases {
                let slots = schedule.days[day] ?? []
                let rendered = slots.map { slot in
                    switch slot.value {
                    case .heating(let targetCelsius):
                        return "\(Self.minuteText(slot.startMinute))=\(trimmedScheduleNumber(targetCelsius))C"
                    case .hotWater(let isOn):
                        return "\(Self.minuteText(slot.startMinute))=\(isOn ? "on" : "off")"
                    }
                }.joined(separator: " ")
                io.write("\(day.rawValue)\t\(rendered)")
            }
        }
        return 0
    }

    private func holiday(kind: IntegrationKind, json: Bool) async throws -> Int {
        guard kind == .hive else { throw CLIError.usage("holiday is currently supported only for hive") }
        let adapter = try makeAdapter(kind)
        guard let hiveAdapter = adapter as? any HiveHolidayModeAdapter else {
            throw CLIError.unsupportedIntegration(kind.rawValue)
        }
        try await adapter.start()
        let mode = try await hiveAdapter.holidayMode()

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .custom { date, dateEncoder in
                var container = dateEncoder.singleValueContainer()
                try container.encode(self.iso8601Text(date))
            }
            io.write(String(decoding: try encoder.encode(mode), as: UTF8.self))
        } else {
            io.write([
                "status=\(mode.status.rawValue)",
                "enabled=\(mode.enabled)",
                "active=\(mode.active)",
                "start=\(mode.startsAt.map(iso8601Text) ?? "unknown")",
                "end=\(mode.endsAt.map(iso8601Text) ?? "unknown")",
                "temperature=\(mode.temperatureCelsius.map { trimmedScheduleNumber($0) + "C" } ?? "unknown")"
            ].joined(separator: "\t"))
        }
        return 0
    }

    private func automation(kind: IntegrationKind, deviceQuery: String, json: Bool) async throws -> Int {
        guard kind == .tapo else { throw CLIError.usage("automation is currently supported only for tapo") }
        let adapter = try makeAdapter(kind)
        guard let automationAdapter = adapter as? any DeviceAutomationControllingAdapter else {
            throw CLIError.unsupportedIntegration(kind.rawValue)
        }
        try await adapter.start()
        let devices = try await adapter.discoverDevices()
        guard let device = try matchDevice(devices, query: deviceQuery) else {
            throw CLIError.deviceNotFound(deviceQuery)
        }
        let snapshot = try await automationAdapter.automationSnapshot(deviceID: device.id)
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            io.write(String(decoding: try encoder.encode(snapshot), as: UTF8.self))
        } else {
            printAutomationSnapshot(snapshot)
        }
        return 0
    }

    private func iso8601Text(_ date: Date) -> String {
        fractionalISO8601Formatter().string(from: date)
    }

    private func fractionalISO8601Formatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }

    private func printAutomationSnapshot(_ snapshot: DeviceAutomationSnapshot) {
        if let schedule = snapshot.schedule {
            io.write("schedule\tenabled=\(schedule.isEnabled.map(String.init) ?? "unknown")\tmax=\(schedule.maximumRules.map(String.init) ?? "unknown")\trules=\(schedule.rules.count)")
            for rule in schedule.rules {
                io.write("  \(rule.id ?? "new")\t\(rule.isEnabled ? "enabled" : "disabled")\t\(automationTimeText(rule.time))\t\(repeatText(rule.repeatDays))\tstates=\(desiredStatesText(rule.desiredStates))")
            }
        }
        if let countdown = snapshot.countdown {
            io.write("timer\tenabled=\(countdown.isEnabled.map(String.init) ?? "unknown")\tmax=\(countdown.maximumRules.map(String.init) ?? "unknown")\trules=\(countdown.rules.count)")
            for rule in countdown.rules {
                io.write("  \(rule.id ?? "new")\t\(rule.isEnabled ? "enabled" : "disabled")\tdelay=\(rule.delaySeconds)s\tremaining=\(rule.remainingSeconds)s\tstates=\(desiredStatesText(rule.desiredStates))")
            }
        }
        if let awayMode = snapshot.awayMode {
            io.write("away-mode\tenabled=\(awayMode.isEnabled.map(String.init) ?? "unknown")\tmax=\(awayMode.maximumRules.map(String.init) ?? "unknown")\trules=\(awayMode.rules.count)")
            for rule in awayMode.rules {
                io.write("  \(rule.id ?? "new")\t\(rule.isEnabled ? "enabled" : "disabled")\t\(automationTimeText(rule.startTime)) to \(automationTimeText(rule.endTime))\t\(repeatText(rule.repeatDays))\tfrequency=\(rule.frequency.map(String.init) ?? "default")")
            }
        }
    }

    private func automationTimeText(_ time: DeviceAutomationTime) -> String {
        switch time {
        case .clock(let hour, let minute):
            return String(format: "%02d:%02d", hour, minute)
        case .sunrise(let offset):
            return "sunrise\(solarOffsetText(offset))"
        case .sunset(let offset):
            return "sunset\(solarOffsetText(offset))"
        case .unsupported(let kind, let minuteOfDay, let offsetMinutes):
            var text = "unsupported(\(kind)"
            if let minuteOfDay { text += ",minute=\(minuteOfDay)" }
            if let offsetMinutes { text += ",offset=\(offsetMinutes)" }
            return text + ")"
        }
    }

    private func solarOffsetText(_ offset: Int) -> String {
        if offset == 0 { return "" }
        return offset > 0 ? "+\(offset)m" : "\(offset)m"
    }

    private func repeatText(_ repeatDays: WeekdaySet?) -> String {
        guard let repeatDays else { return "once" }
        switch repeatDays {
        case .everyDay: return "daily"
        case .weekdays: return "weekdays"
        case .weekend: return "weekend"
        case .none: return "never"
        default:
            let days: [(WeekdaySet, String)] = [
                (.sunday, "Sun"), (.monday, "Mon"), (.tuesday, "Tue"), (.wednesday, "Wed"),
                (.thursday, "Thu"), (.friday, "Fri"), (.saturday, "Sat")
            ]
            return days.filter { repeatDays.contains($0.0) }.map(\.1).joined(separator: ",")
        }
    }

    private func desiredStatesText(_ states: [String: JSONValue]) -> String {
        states.keys.sorted().map { key in
            "\(key)=\(automationStateValueText(states[key] ?? .null))"
        }.joined(separator: ",")
    }

    private func automationStateValueText(_ value: JSONValue) -> String {
        switch value {
        case .string(let value): return value
        case .number(let value): return value.rounded() == value ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        case .object, .array:
            return (try? value.encodedString()) ?? "complex"
        }
    }

    private func makeAdapter(_ kind: IntegrationKind) throws -> any IntegrationAdapter {
        try adapterFactory(kind, credentialStore)
    }

    private func integrationKind(_ rawValue: String) throws -> IntegrationKind {
        guard let kind = IntegrationKind(rawValue: rawValue.lowercased()), kind == .tapo || kind == .hive || kind == .ring else {
            throw CLIError.unsupportedIntegration(rawValue)
        }
        return kind
    }

    private func requireExactPositionals(_ parsed: ParsedArguments, count: Int) throws {
        guard parsed.positional.count == count else {
            throw CLIError.usage("Unexpected or missing argument\n\n\(Self.usage)")
        }
    }

    private func requireInput(_ prompt: String, sensitive: Bool) throws -> String {
        guard let value = io.read(prompt, sensitive), !value.isEmpty else {
            throw CLIError.usage("Input is required")
        }
        return value
    }

    private func matchDevice(_ devices: [Device], query: String) throws -> Device? {
        let lowered = query.lowercased()
        if let exactID = devices.first(where: { $0.id.rawValue == query || $0.nativeID == query }) {
            return exactID
        }
        let exactNameMatches = devices.filter { $0.name.lowercased() == lowered }
        if exactNameMatches.count == 1 {
            return exactNameMatches[0]
        }
        if exactNameMatches.count > 1 {
            throw CLIError.ambiguousDevice(query)
        }
        let matches = devices.filter { $0.name.lowercased().contains(lowered) || $0.id.rawValue.lowercased().contains(lowered) }
        if matches.count > 1 {
            throw CLIError.ambiguousDevice(query)
        }
        return matches.first
    }

    private static func minuteText(_ minute: Int) -> String {
        String(format: "%02d:%02d", minute / 60, minute % 60)
    }

    private func trimmedScheduleNumber(_ value: Double) -> String {
        value.rounded() == value ? String(Int(value)) : String(value)
    }

    public static func command(from words: [String]) throws -> DeviceCommand {
        guard let name = words.first?.lowercased() else { throw CLIError.usage("Missing device command") }
        func argument(_ index: Int, _ label: String) throws -> String {
            guard words.count > index else { throw CLIError.usage("Missing \(label) for \(name)") }
            return words[index]
        }
        func intArgument(_ index: Int, _ label: String) throws -> Int {
            guard let value = Int(try argument(index, label)) else { throw CLIError.usage("\(label) must be an integer") }
            return value
        }
        func doubleArgument(_ index: Int, _ label: String) throws -> Double {
            guard let value = Double(try argument(index, label)) else { throw CLIError.usage("\(label) must be a number") }
            return value
        }
        func boolArgument(_ index: Int) throws -> Bool {
            switch try argument(index, "on/off").lowercased() {
            case "on", "true", "1": return true
            case "off", "false", "0": return false
            default: throw CLIError.usage("Expected on or off")
            }
        }

        switch name {
        case "power":
            guard words.count == 2 else { throw CLIError.usage("power requires on/off") }
            return .setPower(try boolArgument(1))
        case "brightness":
            guard words.count == 2 else { throw CLIError.usage("brightness requires percent") }
            return .setBrightness(percent: try intArgument(1, "percent"))
        case "color-hsv":
            guard words.count == 3 || words.count == 4 else { throw CLIError.usage("color-hsv requires hue saturation [brightness]") }
            return .setColorHSV(hue: try intArgument(1, "hue"), saturation: try intArgument(2, "saturation"), brightness: words.count == 4 ? try intArgument(3, "brightness") : nil)
        case "color-temperature":
            guard words.count == 2 || words.count == 3 else { throw CLIError.usage("color-temperature requires kelvin [brightness]") }
            return .setColorTemperature(kelvin: try intArgument(1, "kelvin"), brightness: words.count == 3 ? try intArgument(2, "brightness") : nil)
        case "light-effect":
            guard words.count == 2 else { throw CLIError.usage("light-effect requires an effect id") }
            return .setLightEffect(effectID: words[1])
        case "clear-light-effect":
            guard words.count == 1 else { throw CLIError.usage("clear-light-effect takes no arguments") }
            return .clearLightEffect
        case "thermostat-setpoint":
            guard words.count == 2 else { throw CLIError.usage("thermostat-setpoint requires celsius") }
            return .setThermostatSetpoint(celsius: try doubleArgument(1, "celsius"))
        case "thermostat-mode":
            guard words.count == 2, let mode = ThermostatMode(rawValue: words[1].lowercased()) else { throw CLIError.usage("thermostat-mode requires schedule, manual, heat or off") }
            return .setThermostatMode(mode)
        case "heating-boost":
            guard words.count == 3 else { throw CLIError.usage("heating-boost requires minutes target-celsius") }
            return .startHeatingBoost(minutes: try intArgument(1, "minutes"), targetCelsius: try doubleArgument(2, "target-celsius"))
        case "stop-heating-boost":
            guard words.count == 1 else { throw CLIError.usage("stop-heating-boost takes no arguments") }
            return .stopHeatingBoost
        case "heat-on-demand":
            guard words.count == 2 else { throw CLIError.usage("heat-on-demand requires on/off") }
            return .setHeatOnDemand(try boolArgument(1))
        case "hot-water-mode":
            guard words.count == 2, let mode = HotWaterMode(rawValue: words[1].lowercased()) else { throw CLIError.usage("hot-water-mode requires schedule, manual or off") }
            return .setHotWaterMode(mode)
        case "hot-water-boost":
            guard words.count == 2 else { throw CLIError.usage("hot-water-boost requires minutes") }
            return .startHotWaterBoost(minutes: try intArgument(1, "minutes"))
        case "stop-hot-water-boost":
            guard words.count == 1 else { throw CLIError.usage("stop-hot-water-boost takes no arguments") }
            return .stopHotWaterBoost
        case "camera-light":
            guard words.count == 2 else { throw CLIError.usage("camera-light requires on/off") }
            return .setCameraLight(try boolArgument(1))
        case "siren":
            guard words.count == 2 else { throw CLIError.usage("siren requires on/off") }
            return .setSiren(try boolArgument(1))
        default:
            throw CLIError.usage("Unknown device command \(name)")
        }
    }

    public static let usage = """
    Usage:
      homecore-cli login <tapo|hive|ring> [--username USER]
      homecore-cli login ring --refresh-token
      homecore-cli list <tapo|hive|ring> [--json]
      homecore-cli control <tapo|hive|ring> <device-id-or-name> <command> [args] [--yes]
      homecore-cli schedule hive <device-id-or-name> [--json]
      homecore-cli schedule hive <device-id-or-name> --set-file PATH --yes
      homecore-cli holiday hive [--json]
      homecore-cli automation tapo <device-id-or-name> [--json]

    Commands:
      power on|off
      brightness PERCENT
      color-hsv HUE SATURATION [BRIGHTNESS]
      color-temperature KELVIN [BRIGHTNESS]
      light-effect EFFECT_ID | clear-light-effect
      thermostat-setpoint CELSIUS | thermostat-mode schedule|manual|heat|off
      heating-boost MINUTES TARGET_CELSIUS | stop-heating-boost | heat-on-demand on|off
      hot-water-mode schedule|manual|off | hot-water-boost MINUTES | stop-hot-water-boost
      camera-light on|off
      siren on|off

    Passwords, verification codes and refresh tokens are always entered at hidden prompts so they do not appear in process arguments. Thermostat, Heat-on-Demand, hot-water, siren and schedule-write commands require --yes. Schedule files use the JSON form emitted by `schedule ... --json`. `holiday hive` and `automation` are read-only; Hive holiday-mode writes are not exposed through this CLI, and the Tapo automation command prints device-local schedules, countdown timers and away-mode rules.

    Set HOMECORE_CAPTURE_DIR to a directory outside the repository to record sanitized HTTP evidence in http-capture.jsonl for live-account debugging. The wrapper redacts credentials, tokens, emails, identifiers, serials, locations and binary media before writing, and the directory/file are user-only on macOS; review captures before sharing or converting them into fixtures.
    """
}
