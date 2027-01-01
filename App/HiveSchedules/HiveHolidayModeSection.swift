import SwiftUI
import HomeCore

/// Narrow adapter boundary for Hive's account-level Holiday mode. The adapter
/// cast is confined to the production bridge below; view code only sees Hive
/// value types and an explicit backend object.
protocol HiveHolidayModeBackend: Sendable {
    func loadHolidayMode() async throws -> HiveHolidayMode
    func scheduleHolidayMode(startsAt: Date, endsAt: Date, temperatureCelsius: Double) async throws
    func cancelHolidayMode() async throws
}

struct HomeControllerHiveHolidayModeBackend: HiveHolidayModeBackend {
    let controller: HomeController
    let integrationID: IntegrationID

    func loadHolidayMode() async throws -> HiveHolidayMode {
        let hive = try await holidayAdapter()
        return try await hive.holidayMode()
    }

    func scheduleHolidayMode(startsAt: Date, endsAt: Date, temperatureCelsius: Double) async throws {
        let hive = try await holidayAdapter()
        try await hive.scheduleHolidayMode(
            startsAt: startsAt,
            endsAt: endsAt,
            temperatureCelsius: temperatureCelsius
        )
    }

    func cancelHolidayMode() async throws {
        let hive = try await holidayAdapter()
        try await hive.cancelHolidayMode()
    }

    private func holidayAdapter() async throws -> any HiveHolidayModeAdapter {
        guard let adapter = await controller.adapter(id: integrationID) else {
            throw HomeCoreError.notConfigured("No adapter registered for \(integrationID.rawValue)")
        }
        guard let hive = adapter as? any HiveHolidayModeAdapter else {
            throw HomeCoreError.unsupported("Integration \(integrationID.rawValue) does not support Hive Holiday mode")
        }
        return hive
    }
}

/// Account-level Hive Holiday mode. Off / Scheduled / Active are read from Hive
/// itself, never inferred from local dates, and every write is confirmed with
/// the exact dates and target shown in the confirmation.
struct HiveHolidayModeSection: View {
    let backend: any HiveHolidayModeBackend
    var readOnly: Bool = false

    @State private var mode: HiveHolidayMode?
    @State private var loadFailed = false
    @State private var failureCopy: String?
    @State private var isWorking = false
    @State private var startsAt = Date()
    @State private var endsAt = Date().addingTimeInterval(24 * 60 * 60)
    @State private var targetCelsius = 18.0
    @State private var pendingConfirmation: HolidayConfirmation?

    private struct HolidayConfirmation: Identifiable {
        var id: String
        var title: String
        var message: String
        var actionTitle: String
        var apply: () -> Void
    }

    private var statusCopy: String {
        guard let mode else { return "Not checked yet" }
        switch mode.status {
        case .active: return "Active now"
        case .scheduled: return "Scheduled"
        case .off: return "Off"
        }
    }

    private var detailCopy: String? {
        guard let mode, mode.status != .off else { return nil }
        let dates = [mode.startsAt.map(Self.dateCopy), mode.endsAt.map(Self.dateCopy)]
            .compactMap { $0 }
            .joined(separator: " → ")
        let temperature = mode.temperatureCelsius.map { Self.temperatureCopy($0) } ?? "target not reported"
        return dates.isEmpty ? "Hive reports Holiday mode without dates. \(temperature)." : "\(dates) · \(temperature)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HStack(spacing: Theme.Spacing.headerToContent) {
                Text("Holiday mode")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Spacer(minLength: Theme.Spacing.headerToContent)
                Text(statusCopy)
                    .font(.callout.weight(.medium))
                    .foregroundColor(
                        mode?.status == .active
                            ? Theme.StateColors.warning.color
                            : Theme.Colors.textSecondary.color
                    )
                    .accessibilityIdentifier("hiveHoliday.status")
            }

            if let detailCopy {
                Text(detailCopy)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if loadFailed {
                Text("Hive didn’t report Holiday mode. Check the Hive connection and try again.")
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hiveHoliday.loadFailure")
            }

            if readOnly {
                Text("Holiday mode changes are unavailable in sample mode.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                DatePicker("Starts", selection: $startsAt, displayedComponents: [.date, .hourAndMinute])
                    .disabled(isWorking)
                    .accessibilityIdentifier("hiveHoliday.starts")
                DatePicker("Ends", selection: $endsAt, displayedComponents: [.date, .hourAndMinute])
                    .disabled(isWorking)
                    .accessibilityIdentifier("hiveHoliday.ends")

                HStack(spacing: Theme.Spacing.controlRow) {
                    Text("Target \(Self.temperatureCopy(targetCelsius))")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Spacer(minLength: Theme.Spacing.headerToContent)
                    Button {
                        targetCelsius = max(HiveHolidayMode.minimumTemperatureCelsius, targetCelsius - 0.5)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)
                    .accessibilityLabel("Lower holiday target")
                    Button {
                        targetCelsius = min(HiveHolidayMode.maximumTemperatureCelsius, targetCelsius + 0.5)
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                    .buttonStyle(.plain)
                    .disabled(isWorking)
                    .accessibilityLabel("Raise holiday target")
                }

                Button("Review holiday mode") {
                    requestSchedule()
                }
                .buttonStyle(.shellSecondary)
                .disabled(isWorking || endsAt <= startsAt)
                .accessibilityIdentifier("hiveHoliday.review")

                if mode?.status != .off && mode != nil {
                    Button("Cancel Holiday mode") {
                        requestCancel()
                    }
                    .buttonStyle(.shellSecondary)
                    .disabled(isWorking)
                    .accessibilityIdentifier("hiveHoliday.cancel")
                }
            }

            if let failureCopy {
                Text(failureCopy)
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("hiveHoliday.failure")
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(Theme.Colors.surface.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveHoliday.section")
        .task { await load() }
        .alert(item: $pendingConfirmation) { confirmation in
            Alert(
                title: Text(confirmation.title),
                message: Text(confirmation.message),
                primaryButton: .default(Text(confirmation.actionTitle)) {
                    pendingConfirmation = nil
                    confirmation.apply()
                },
                secondaryButton: .cancel {
                    pendingConfirmation = nil
                }
            )
        }
    }

    private func requestSchedule() {
        let startCopy = Self.dateCopy(startsAt)
        let endCopy = Self.dateCopy(endsAt)
        let temperatureCopy = Self.temperatureCopy(targetCelsius)
        pendingConfirmation = HolidayConfirmation(
            id: "schedule",
            title: "Schedule Holiday mode?",
            message: "Hive will hold the heating at \(temperatureCopy) from \(startCopy) to \(endCopy). Nothing is sent until you confirm.",
            actionTitle: "Schedule",
            apply: {
                perform {
                    try await backend.scheduleHolidayMode(
                        startsAt: startsAt,
                        endsAt: endsAt,
                        temperatureCelsius: targetCelsius
                    )
                }
            }
        )
    }

    private func requestCancel() {
        pendingConfirmation = HolidayConfirmation(
            id: "cancel",
            title: "Cancel Holiday mode?",
            message: "Hive resumes the ordinary heating schedule. Nothing is sent until you confirm.",
            actionTitle: "Cancel Holiday mode",
            apply: {
                perform {
                    try await backend.cancelHolidayMode()
                }
            }
        )
    }

    private func perform(_ operation: @escaping @Sendable () async throws -> Void) {
        isWorking = true
        failureCopy = nil
        Task { @MainActor in
            do {
                try await operation()
                failureCopy = nil
            } catch {
                failureCopy = "Hive did not confirm that change. Reopen this page to see Hive’s current Holiday mode."
            }
            isWorking = false
            await load()
        }
    }

    private func load() async {
        isWorking = true
        do {
            mode = try await backend.loadHolidayMode()
            loadFailed = false
        } catch {
            mode = nil
            loadFailed = true
        }
        isWorking = false
    }

    private static func dateCopy(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func temperatureCopy(_ celsius: Double) -> String {
        let rounded = (celsius * 10).rounded() / 10
        return "\(rounded.formatted(.number.precision(.fractionLength(0...1)))) °C"
    }
}
