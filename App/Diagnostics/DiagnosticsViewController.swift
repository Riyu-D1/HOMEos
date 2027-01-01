import UIKit
import HomeCore
import Darwin

/// Read-only backend diagnostics surface. This screen intentionally offers no
/// sign-in, sign-out, refresh or device-command controls: every mutating or
/// network-triggering action belongs to the product shell (or the approved QR
/// phone sign-in flow), never to a debug screen.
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
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task {
                await self?.refreshSnapshot()
            }
        }
    }

    deinit {
        eventTask?.cancel()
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

        let readOnlyNotice = UILabel()
        readOnlyNotice.text = "Read-only diagnostics. Sign in, sign out, refresh and device controls live in the HOMEos shell."
        readOnlyNotice.numberOfLines = 0
        readOnlyNotice.font = .preferredFont(forTextStyle: .footnote)
        readOnlyNotice.textColor = .secondaryLabel
        readOnlyNotice.accessibilityIdentifier = "diagnostics.readOnlyNotice"
        rootStack.addArrangedSubview(readOnlyNotice)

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

        rootStack.addArrangedSubview(sectionTitle("Devices"))
        devicesStack.axis = .vertical
        devicesStack.spacing = 8
        devicesStack.accessibilityIdentifier = "diagnostics.devices"
        rootStack.addArrangedSubview(devicesStack)

        rootStack.addArrangedSubview(sectionTitle("Event log"))
        eventLogView.isEditable = false
        eventLogView.isSelectable = false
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

    private var attachedController: HomeController?
    private var lastStartupMessage: String?
    private var lastStartupError: String?
    private var lastIsActive: Bool?

    func updateBackendState(controller: HomeController?, startupMessage: String?, startupError: String?, isActive: Bool) {
        let becameActive = isActive && lastIsActive == false
        lastIsActive = isActive
        if let startupError, startupError != lastStartupError {
            lastStartupError = startupError
            statusLabel.text = "HOMEos backend diagnostics\nStartup failed: \(startupError)"
            appendEventLine("startup failed: \(startupError)")
        }
        if let startupMessage, startupMessage != lastStartupMessage {
            lastStartupMessage = startupMessage
            appendEventLine(startupMessage)
        }
        guard let controller else {
            if startupError == nil {
                statusLabel.text = "HOMEos backend diagnostics\nStarting HomeCore…"
            }
            return
        }
        attachIfNeeded(controller)
        if becameActive {
            Task {
                await refreshSnapshot()
            }
        }
    }

    private func attachIfNeeded(_ controller: HomeController) {
        if attachedController === controller { return }
        attachedController = controller
        self.controller = controller
        startEventStream(controller: controller)
        Task {
            await refreshSnapshot()
        }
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
            empty.text = "No devices discovered yet. Sign in to an integration from the HOMEos shell."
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

    /// Read-only integration summary. No sign-in, refresh or sign-out controls.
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
        return container
    }

    /// Read-only device summary. State changes are made only from the shell.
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
