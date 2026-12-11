import UIKit
import HomeCore
import Security
import Darwin

private enum DiagnosticsSwitchCommand {
    case power
    case cameraLight
}

private final class IntegrationButton: UIButton {
    var kind: IntegrationKind = .tapo
}

private final class CommandButton: UIButton {
    var deviceID: DeviceID?
    var command: DeviceCommand?
}

private final class DeviceSwitch: UISwitch {
    var deviceID: DeviceID?
    var commandKind: DiagnosticsSwitchCommand = .power
}

final class DiagnosticsViewController: UIViewController {
    private var controller: HomeController?
    private var eventTask: Task<Void, Never>?
    private var refreshScheduled = false
    private let launchedAt = Date()
    private var stateChangeCount = 0
    private var commandCompletedCount = 0
    private var commandFailedCount = 0
    private var peakMemoryBytes: UInt64 = 0
    private var initialBatteryPercent: Int?
    private var lowestBatteryPercent: Int?
    private var worstThermalState: ProcessInfo.ThermalState = .nominal

    private let scrollView = UIScrollView()
    private let rootStack = UIStackView()
    private let statusLabel = UILabel()
    private let integrationsStack = UIStackView()
    private let devicesStack = UIStackView()
    private let eventLogView = UITextView()
    private var eventLines: [String] = []

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "HOMEos diagnostics"
        view.backgroundColor = .systemBackground
        UIDevice.current.isBatteryMonitoringEnabled = true
        buildLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationDidEnterForeground), name: UIApplication.didBecomeActiveNotification, object: nil)
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task {
                await self?.refreshSnapshot()
            }
        }
        startBackend()
    }

    deinit {
        eventTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private func buildLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])

        rootStack.axis = .vertical
        rootStack.spacing = 16
        rootStack.layoutMargins = UIEdgeInsets(top: 16, left: 16, bottom: 24, right: 16)
        rootStack.isLayoutMarginsRelativeArrangement = true
        rootStack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            rootStack.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])

        statusLabel.text = "HOMEos backend diagnostics\nStarting HomeCore…"
        statusLabel.numberOfLines = 0
        statusLabel.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        statusLabel.accessibilityIdentifier = "diagnostics.status"
        rootStack.addArrangedSubview(statusLabel)

        rootStack.addArrangedSubview(sectionTitle("Integrations"))
        integrationsStack.axis = .vertical
        integrationsStack.spacing = 8
        integrationsStack.accessibilityIdentifier = "diagnostics.integrations"
        rootStack.addArrangedSubview(integrationsStack)

        let refreshButton = UIButton(type: .system)
        refreshButton.setTitle("Refresh all now", for: .normal)
        refreshButton.accessibilityIdentifier = "diagnostics.refreshAll"
        refreshButton.addTarget(self, action: #selector(refreshAllTapped), for: .touchUpInside)
        rootStack.addArrangedSubview(refreshButton)

        rootStack.addArrangedSubview(sectionTitle("Devices"))
        devicesStack.axis = .vertical
        devicesStack.spacing = 8
        devicesStack.accessibilityIdentifier = "diagnostics.devices"
        rootStack.addArrangedSubview(devicesStack)

        rootStack.addArrangedSubview(sectionTitle("Event log"))
        eventLogView.isEditable = false
        eventLogView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        eventLogView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        eventLogView.layer.borderColor = UIColor.separator.cgColor
        eventLogView.layer.borderWidth = 1
        eventLogView.heightAnchor.constraint(equalToConstant: 240).isActive = true
        eventLogView.accessibilityIdentifier = "diagnostics.eventLog"
        rootStack.addArrangedSubview(eventLogView)
    }

    private func sectionTitle(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text.uppercased()
        label.font = .preferredFont(forTextStyle: .headline)
        return label
    }

    private func startBackend() {
        Task {
            do {
                let controller = try await HomeController.makeDefault()
                self.controller = controller
                try await controller.start()
                await controller.applicationDidEnterForeground()
                startEventStream(controller: controller)
                let smokeMessage = try await runSecuritySmokeChecks()
                appendEventLine("startup \(smokeMessage)")
                if CommandLine.arguments.contains("--self-test-and-exit") {
                    writeSelfTestResult("HOMEOS_SIMULATOR_TEST: PASS")
                    print("HOMEOS_SIMULATOR_TEST: PASS")
                    fflush(stdout)
                    exit(0)
                }
                await refreshSnapshot()
            } catch {
                if CommandLine.arguments.contains("--self-test-and-exit") {
                    let result = "HOMEOS_SIMULATOR_TEST: FAIL \(String(reflecting: error))"
                    writeSelfTestResult(result)
                    print(result)
                    fflush(stdout)
                    exit(1)
                }
                statusLabel.text = "HOMEos backend diagnostics\nStartup failed: \(error.localizedDescription)"
                appendEventLine("startup failed: \(error.localizedDescription)")
            }
        }
    }

    private func writeSelfTestResult(_ result: String) {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else { return }
        try? result.write(to: documents.appendingPathComponent("self-test-result.txt"), atomically: true, encoding: .utf8)
    }

    private func runSecuritySmokeChecks() async throws -> String {
        guard let controller else { throw HomeCoreError.persistence("HomeController is unavailable") }
        let homeCount = await controller.homes().count
        let credentialKey = CredentialKey(rawValue: "diagnostics.\(UUID().uuidString)")
        let credentials = KeychainCredentialStore(service: "ai.homeos.diagnostics")
        try await credentials.setSecret(Data("first".utf8), for: credentialKey)
        let first = try await credentials.secret(for: credentialKey)
        try await credentials.setSecret(Data("second".utf8), for: credentialKey)
        let second = try await credentials.secret(for: credentialKey)
        try await credentials.setSecret(nil, for: credentialKey)
        let deleted = try await credentials.secret(for: credentialKey)
        guard first == Data("first".utf8), second == Data("second".utf8), deleted == nil else {
            throw HomeCoreError.persistence("Keychain round trip failed")
        }

        var keyError: Unmanaged<CFError>?
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 1024,
            kSecAttrIsPermanent as String: false
        ]
        guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &keyError),
              SecKeyCopyPublicKey(privateKey) != nil else {
            throw keyError?.takeRetainedValue() ?? HomeCoreError.persistence("Security RSA key generation failed")
        }
        return "HomeCore started with \(homeCount) home; Keychain and Security checks passed"
    }

    private func startEventStream(controller: HomeController) {
        eventTask?.cancel()
        eventTask = Task { [weak self] in
            let stream = await controller.eventStream()
            for await event in stream {
                if Task.isCancelled { break }
                await MainActor.run {
                    self?.record(event)
                    self?.scheduleRefreshSnapshot()
                }
            }
        }
    }

    private func record(_ event: HomeEvent) {
        switch event.kind {
        case .deviceUpdated, .deviceStateChanged:
            stateChangeCount += 1
        case .commandCompleted:
            commandCompletedCount += 1
        case .commandFailed:
            commandFailedCount += 1
        default:
            break
        }
        appendEventLine("\(Self.timeFormatter.string(from: event.occurredAt)) \(event.kind.rawValue): \(event.summary)")
    }

    private func appendEventLine(_ line: String) {
        eventLines.append(line)
        if eventLines.count > 200 {
            eventLines.removeFirst(eventLines.count - 200)
        }
        eventLogView.text = eventLines.joined(separator: "\n")
        if eventLogView.text.count > 0 {
            let end = NSRange(location: eventLogView.text.count - 1, length: 0)
            eventLogView.scrollRangeToVisible(end)
        }
    }

    private func scheduleRefreshSnapshot() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: 200_000_000)
            refreshScheduled = false
            await refreshSnapshot()
        }
    }

    private func refreshSnapshot() async {
        guard let controller else { return }
        let integrations = await controller.integrations()
        let devices = await controller.devices()
        let health = await controller.adapterHealth()
        let loading = await controller.loadingState()
        render(integrations: integrations, devices: devices, health: health, loading: loading)
    }

    private func render(integrations: [IntegrationInstance], devices: [Device], health: [IntegrationID: AdapterHealth], loading: LoadingState) {
        renderStatus(devices: devices, loading: loading)
        integrationsStack.arrangedSubviews.forEach { view in
            integrationsStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        for kind in IntegrationKind.allCases {
            let integration = integrations.first { $0.kind == kind }
            let integrationHealth = integration.flatMap { health[$0.id] } ?? integration?.health ?? .notConfigured
            integrationsStack.addArrangedSubview(integrationRow(kind: kind, integration: integration, health: integrationHealth))
        }

        devicesStack.arrangedSubviews.forEach { view in
            devicesStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        if devices.isEmpty {
            let empty = UILabel()
            empty.text = "No devices discovered yet. Sign in to an integration above."
            empty.numberOfLines = 0
            devicesStack.addArrangedSubview(empty)
        } else {
            for device in devices {
                devicesStack.addArrangedSubview(deviceRow(device))
            }
        }
    }

    private func renderStatus(devices: [Device], loading: LoadingState) {
        let uptime = Int(Date().timeIntervalSince(launchedAt))
        let hours = uptime / 3600
        let minutes = (uptime % 3600) / 60
        let seconds = uptime % 60
        var lines = [
            "HOMEos backend diagnostics — not the product UI",
            String(format: "uptime %02d:%02d:%02d · devices %d · state changes %d · commands ok/failed %d/%d", hours, minutes, seconds, devices.count, stateChangeCount, commandCompletedCount, commandFailedCount),
            "loading: \(loading.isBusy ? "busy" : "idle") · refreshing \(loading.refreshingIntegrationIDs.count) · executing \(loading.executingDeviceIDs.count)"
        ]
        if let memory = residentMemoryBytes() {
            peakMemoryBytes = max(peakMemoryBytes, memory)
            lines.append("memory \(String(format: "%.1f", Double(memory) / 1_048_576)) MB resident · peak \(String(format: "%.1f", Double(peakMemoryBytes) / 1_048_576)) MB")
        }
        let thermalState = ProcessInfo.processInfo.thermalState
        if thermalRank(thermalState) > thermalRank(worstThermalState) {
            worstThermalState = thermalState
        }
        var batteryThermalLine: String
        if UIDevice.current.batteryLevel >= 0 {
            let batteryPercent = Int(UIDevice.current.batteryLevel * 100)
            if initialBatteryPercent == nil {
                initialBatteryPercent = batteryPercent
            }
            lowestBatteryPercent = min(lowestBatteryPercent ?? batteryPercent, batteryPercent)
            batteryThermalLine = "battery \(batteryPercent)%"
            if let initialBatteryPercent {
                batteryThermalLine += " · start \(initialBatteryPercent)%"
            }
            if let lowestBatteryPercent {
                batteryThermalLine += " · lowest \(lowestBatteryPercent)%"
            }
            batteryThermalLine += " · thermal \(thermalStateDescription(thermalState))"
        } else {
            batteryThermalLine = "thermal \(thermalStateDescription(thermalState))"
        }
        if worstThermalState != thermalState {
            batteryThermalLine += " · worst \(thermalStateDescription(worstThermalState))"
        }
        lines.append(batteryThermalLine)
        statusLabel.text = lines.joined(separator: "\n")
    }

    private func integrationRow(kind: IntegrationKind, integration: IntegrationInstance?, health: AdapterHealth) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 5
        container.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        container.isLayoutMarginsRelativeArrangement = true
        container.layer.borderColor = UIColor.separator.cgColor
        container.layer.borderWidth = 1

        let title = UILabel()
        let displayName = integration?.displayName ?? kind.rawValue.capitalized
        title.text = "\(displayName): \(health.state.rawValue)"
        title.font = .preferredFont(forTextStyle: .headline)
        container.addArrangedSubview(title)

        let detail = UILabel()
        detail.text = health.message ?? "No diagnostic message"
        detail.numberOfLines = 0
        detail.font = .preferredFont(forTextStyle: .caption1)
        detail.textColor = .secondaryLabel
        container.addArrangedSubview(detail)

        let buttons = UIStackView()
        buttons.axis = .horizontal
        buttons.spacing = 12
        buttons.distribution = .fillEqually
        buttons.addArrangedSubview(integrationButton(title: "Sign in", kind: kind, action: #selector(signInTapped(_:)), identifier: "diagnostics.signIn.\(kind.rawValue)"))
        buttons.addArrangedSubview(integrationButton(title: "Refresh", kind: kind, action: #selector(refreshIntegrationTapped(_:)), identifier: "diagnostics.refresh.\(kind.rawValue)"))
        buttons.addArrangedSubview(integrationButton(title: "Sign out", kind: kind, action: #selector(signOutTapped(_:)), identifier: "diagnostics.signOut.\(kind.rawValue)"))
        container.addArrangedSubview(buttons)
        return container
    }

    private func integrationButton(title: String, kind: IntegrationKind, action: Selector, identifier: String) -> IntegrationButton {
        let button = IntegrationButton(type: .system)
        button.setTitle(title, for: .normal)
        button.kind = kind
        button.accessibilityIdentifier = identifier
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    private func deviceRow(_ device: Device) -> UIView {
        let container = UIStackView()
        container.axis = .vertical
        container.spacing = 6
        container.layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        container.isLayoutMarginsRelativeArrangement = true
        container.layer.borderColor = UIColor.separator.cgColor
        container.layer.borderWidth = 1

        let title = UILabel()
        title.text = "\(device.name) · \(device.integrationID.rawValue) · \(device.connectivity.rawValue)"
        title.font = .preferredFont(forTextStyle: .headline)
        title.numberOfLines = 0
        container.addArrangedSubview(title)

        let detail = UILabel()
        detail.text = stateSummary(device)
        detail.numberOfLines = 0
        detail.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        detail.textColor = .secondaryLabel
        container.addArrangedSubview(detail)

        let controls = UIStackView()
        controls.axis = .horizontal
        controls.spacing = 12
        controls.alignment = .center

        if device.supports(.power) {
            controls.addArrangedSubview(labelledSwitch(title: "Power", device: device, commandKind: .power, isOn: device.state[.power]?.boolValue ?? false))
        }
        if device.supports(.cameraLight) {
            controls.addArrangedSubview(labelledSwitch(title: "Cam light", device: device, commandKind: .cameraLight, isOn: device.state[.cameraLightOn]?.boolValue ?? false))
        }
        container.addArrangedSubview(controls)

        let commandButtons = UIStackView()
        commandButtons.axis = .horizontal
        commandButtons.spacing = 8
        commandButtons.distribution = .fillEqually
        addCommandButtons(device: device, to: commandButtons)
        if commandButtons.arrangedSubviews.isEmpty {
            let none = UILabel()
            none.text = "No safe one-touch controls exposed for this device"
            none.font = .preferredFont(forTextStyle: .caption1)
            none.textColor = .secondaryLabel
            commandButtons.addArrangedSubview(none)
        }
        container.addArrangedSubview(commandButtons)
        return container
    }

    private func stateSummary(_ device: Device) -> String {
        var parts: [String] = []
        if let power = device.state[.power]?.boolValue { parts.append("power=\(power ? "on" : "off")") }
        if let brightness = device.state[.brightnessPercent]?.intValue { parts.append("brightness=\(brightness)%") }
        if let temperature = device.state[.temperatureCelsius]?.doubleValue { parts.append(String(format: "temperature=%.1f°C", temperature)) }
        if let target = device.state[.targetTemperatureCelsius]?.doubleValue { parts.append(String(format: "target=%.1f°C", target)) }
        if let mode = device.state[.thermostatMode]?.stringValue { parts.append("mode=\(mode)") }
        if let hotWater = device.state[.hotWaterMode]?.stringValue { parts.append("hotWater=\(hotWater)") }
        if let battery = device.state[.batteryPercent]?.intValue { parts.append("battery=\(battery)%") }
        if let watts = device.state[.energyWatts]?.doubleValue { parts.append(String(format: "powerDraw=%.1fW", watts)) }
        if let motion = device.state[.motionDetected]?.boolValue { parts.append("motion=\(motion)") }
        if device.state.isStale { parts.append("stale=true") }
        if !device.state.isReachable { parts.append("reachable=false") }
        return parts.isEmpty ? "No canonical state values reported" : parts.joined(separator: " · ")
    }

    private func labelledSwitch(title: String, device: Device, commandKind: DiagnosticsSwitchCommand, isOn: Bool) -> UIView {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 2
        let label = UILabel()
        label.text = title
        label.font = .preferredFont(forTextStyle: .caption1)
        label.textAlignment = .center
        let control = DeviceSwitch()
        control.deviceID = device.id
        control.commandKind = commandKind
        control.isOn = isOn
        control.accessibilityIdentifier = "diagnostics.switch.\(commandKind).\(device.id.rawValue)"
        control.addTarget(self, action: #selector(deviceSwitchChanged(_:)), for: .valueChanged)
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(control)
        return stack
    }

    private func addCommandButtons(device: Device, to stack: UIStackView) {
        if device.supports(.brightness), let current = device.state[.brightnessPercent]?.intValue {
            stack.addArrangedSubview(commandButton(title: "-10%", deviceID: device.id, command: .setBrightness(percent: max(1, current - 10))))
            stack.addArrangedSubview(commandButton(title: "+10%", deviceID: device.id, command: .setBrightness(percent: min(100, current + 10))))
        }
        if device.supports(.thermostat) {
            let target = device.state[.targetTemperatureCelsius]?.doubleValue ?? 20
            stack.addArrangedSubview(commandButton(title: "-0.5°C", deviceID: device.id, command: .setThermostatSetpoint(celsius: target - 0.5)))
            stack.addArrangedSubview(commandButton(title: "+0.5°C", deviceID: device.id, command: .setThermostatSetpoint(celsius: target + 0.5)))
        }
        if device.supports(.heatingBoost) {
            let target = device.state[.targetTemperatureCelsius]?.doubleValue ?? device.state[.temperatureCelsius]?.doubleValue ?? 20
            stack.addArrangedSubview(commandButton(title: "Boost", deviceID: device.id, command: .startHeatingBoost(minutes: 30, targetCelsius: min(32, target + 1))))
            stack.addArrangedSubview(commandButton(title: "Stop boost", deviceID: device.id, command: .stopHeatingBoost))
        }
        if device.supports(.hotWater) {
            stack.addArrangedSubview(commandButton(title: "HW manual", deviceID: device.id, command: .setHotWaterMode(.manual)))
            stack.addArrangedSubview(commandButton(title: "HW off", deviceID: device.id, command: .setHotWaterMode(.off)))
        }
    }

    private func commandButton(title: String, deviceID: DeviceID, command: DeviceCommand) -> CommandButton {
        let button = CommandButton(type: .system)
        button.setTitle(title, for: .normal)
        button.deviceID = deviceID
        button.command = command
        button.titleLabel?.font = .preferredFont(forTextStyle: .caption1)
        button.accessibilityIdentifier = "diagnostics.command.\(title).\(deviceID.rawValue)"
        button.addTarget(self, action: #selector(commandTapped(_:)), for: .touchUpInside)
        return button
    }

    @objc private func signInTapped(_ sender: IntegrationButton) {
        presentCredentialsPrompt(kind: sender.kind)
    }

    @objc private func refreshIntegrationTapped(_ sender: IntegrationButton) {
        Task {
            guard let controller else { return }
            let id = IntegrationAdapterFactory.canonicalInstanceID(for: sender.kind)
            do {
                try await controller.refreshIntegration(id: id)
                appendEventLine("manual refresh requested for \(sender.kind.rawValue)")
            } catch {
                showError("Refresh failed", error: error)
            }
            await refreshSnapshot()
        }
    }

    @objc private func signOutTapped(_ sender: IntegrationButton) {
        let alert = UIAlertController(title: "Sign out \(sender.kind.rawValue.capitalized)?", message: "This removes the stored session from Keychain but keeps devices cached.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Sign out", style: .destructive) { [weak self] _ in
            Task {
                guard let self, let controller = self.controller else { return }
                let id = IntegrationAdapterFactory.canonicalInstanceID(for: sender.kind)
                do {
                    try await controller.signOutIntegration(id: id)
                    self.appendEventLine("signed out \(sender.kind.rawValue)")
                } catch {
                    self.showError("Sign-out failed", error: error)
                }
                await self.refreshSnapshot()
            }
        })
        present(alert, animated: true)
    }

    @objc private func refreshAllTapped() {
        Task {
            await controller?.refreshAll()
            await refreshSnapshot()
        }
    }

    @objc private func deviceSwitchChanged(_ sender: DeviceSwitch) {
        guard let deviceID = sender.deviceID else { return }
        let command: DeviceCommand
        switch sender.commandKind {
        case .power:
            command = .setPower(sender.isOn)
        case .cameraLight:
            command = .setCameraLight(sender.isOn)
        }
        execute(command, on: deviceID)
    }

    @objc private func commandTapped(_ sender: CommandButton) {
        guard let deviceID = sender.deviceID, let command = sender.command else { return }
        guard command.sensitivity == .sensitive else {
            execute(command, on: deviceID)
            return
        }
        let alert = UIAlertController(
            title: "Confirm device change",
            message: "\(sensitiveCommandDescription(command)) on \(deviceID.rawValue)?",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Send command", style: .default) { [weak self] _ in
            self?.execute(command, on: deviceID)
        })
        present(alert, animated: true)
    }

    private func sensitiveCommandDescription(_ command: DeviceCommand) -> String {
        switch command {
        case .setThermostatSetpoint(let celsius):
            return String(format: "Set the thermostat target to %.1f°C", celsius)
        case .setThermostatMode(let mode):
            return "Set thermostat mode to \(mode.rawValue)"
        case .startHeatingBoost(let minutes, let targetCelsius):
            return String(format: "Start a %d-minute heating boost at %.1f°C", minutes, targetCelsius)
        case .stopHeatingBoost:
            return "Stop the active heating boost"
        case .setHotWaterMode(let mode):
            return "Set hot-water mode to \(mode.rawValue)"
        case .startHotWaterBoost(let minutes):
            return "Start a \(minutes)-minute hot-water boost"
        case .stopHotWaterBoost:
            return "Stop the active hot-water boost"
        case .setSiren(let on):
            return "Turn the siren \(on ? "on" : "off")"
        default:
            return "Send this sensitive command"
        }
    }

    private func execute(_ command: DeviceCommand, on deviceID: DeviceID) {
        Task {
            guard let controller else { return }
            do {
                _ = try await controller.execute(command, on: deviceID)
            } catch {
                showError("Command failed", error: error)
            }
            await refreshSnapshot()
        }
    }

    private func presentCredentialsPrompt(kind: IntegrationKind) {
        let alert = UIAlertController(title: "Sign in to \(kind.rawValue.capitalized)", message: "Credentials are stored only in Keychain by HomeCore.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "Username / email"
            field.keyboardType = .emailAddress
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.accessibilityIdentifier = "diagnostics.username.\(kind.rawValue)"
        }
        alert.addTextField { field in
            field.placeholder = "Password"
            field.isSecureTextEntry = true
            field.accessibilityIdentifier = "diagnostics.password.\(kind.rawValue)"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Sign in", style: .default) { [weak self, weak alert] _ in
            guard let self,
                  let username = alert?.textFields?.first?.text,
                  let password = alert?.textFields?.last?.text,
                  !username.isEmpty,
                  !password.isEmpty else { return }
            Task {
                await self.authenticate(kind: kind, username: username, password: password)
            }
        })
        present(alert, animated: true)
    }

    private func authenticate(kind: IntegrationKind, username: String, password: String) async {
        guard let controller else { return }
        do {
            let adapter = try await controller.configureIntegration(kind)
            guard let authAdapter = adapter as? any InteractiveAuthenticatingAdapter else {
                throw HomeCoreError.unsupported("\(kind.rawValue) does not support interactive authentication")
            }
            try? await adapter.start()
            let continuation = try await authAdapter.beginAuthentication(.usernamePassword(username: username, password: password))
            await handleAuthenticationContinuation(continuation, kind: kind)
        } catch {
            showError("Authentication failed", error: error)
        }
    }

    private func handleAuthenticationContinuation(_ continuation: AuthenticationContinuation, kind: IntegrationKind) async {
        switch continuation {
        case .authenticated:
            appendEventLine("\(kind.rawValue) authenticated")
            guard let controller else { return }
            let id = IntegrationAdapterFactory.canonicalInstanceID(for: kind)
            if let adapter = await controller.adapter(id: id) {
                do {
                    await adapter.stop()
                    try await adapter.start()
                    try await controller.refreshIntegration(id: id)
                } catch {
                    showError("Post-login refresh failed", error: error)
                }
            }
            await refreshSnapshot()
        case .needsOneTimeCode(let prompt):
            presentOneTimeCodePrompt(kind: kind, prompt: prompt)
        case .needsPassword(let prompt):
            showMessage(title: "Authentication input needed", message: prompt)
        case .failed(let message):
            showMessage(title: "Authentication failed", message: message)
        }
    }

    private func presentOneTimeCodePrompt(kind: IntegrationKind, prompt: String) {
        let alert = UIAlertController(title: "Verification code", message: prompt, preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "123456"
            field.keyboardType = .numberPad
            field.accessibilityIdentifier = "diagnostics.otp.\(kind.rawValue)"
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { [weak self] _ in
            Task {
                guard let self, let adapter = await self.interactiveAdapter(kind: kind) else { return }
                await adapter.cancelAuthentication()
            }
        })
        alert.addAction(UIAlertAction(title: "Continue", style: .default) { [weak self, weak alert] _ in
            guard let self, let code = alert?.textFields?.first?.text, !code.isEmpty else { return }
            Task {
                do {
                    guard let adapter = await self.interactiveAdapter(kind: kind) else {
                        throw HomeCoreError.notConfigured("No \(kind.rawValue) adapter is configured")
                    }
                    let continuation = try await adapter.continueAuthentication(.oneTimeCode(code))
                    await self.handleAuthenticationContinuation(continuation, kind: kind)
                } catch {
                    self.showError("Verification failed", error: error)
                }
            }
        })
        present(alert, animated: true)
    }

    private func interactiveAdapter(kind: IntegrationKind) async -> (any InteractiveAuthenticatingAdapter)? {
        guard let controller else { return nil }
        let id = IntegrationAdapterFactory.canonicalInstanceID(for: kind)
        guard let adapter = await controller.adapter(id: id) else { return nil }
        return adapter as? any InteractiveAuthenticatingAdapter
    }

    private func showError(_ title: String, error: Error) {
        showMessage(title: title, message: error.localizedDescription)
    }

    private func showMessage(title: String, message: String) {
        appendEventLine("\(title): \(message)")
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    @objc private func applicationDidEnterBackground() {
        Task {
            await controller?.applicationDidEnterBackground()
        }
    }

    @objc private func applicationDidEnterForeground() {
        Task {
            await controller?.applicationDidEnterForeground()
            await refreshSnapshot()
        }
    }

    private func thermalStateDescription(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }

    private func thermalRank(_ state: ProcessInfo.ThermalState) -> Int {
        switch state {
        case .nominal: return 0
        case .fair: return 1
        case .serious: return 2
        case .critical: return 3
        @unknown default: return -1
        }
    }

    private func residentMemoryBytes() -> UInt64? {
        var info = mach_task_basic_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { integerPointer in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), integerPointer, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return UInt64(info.resident_size)
    }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UINavigationController(rootViewController: DiagnosticsViewController())
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
