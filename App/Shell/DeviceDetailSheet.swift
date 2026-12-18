import SwiftUI
import HomeAppCore
import HomeCore

/// Confirmation copy captured at proposal time and bound to the exact central
/// HomeStore sensitive-request ID returned for that proposal. The copy fields
/// are copied verbatim from `DeviceCommandProposal`; HomeStore remains the
/// execution authority and does not need to own presentation copy.
struct ShellSensitiveCommandConfirmation: Identifiable, Equatable {
    var requestID: UUID
    var title: String
    var message: String
    var actionTitle: String

    var id: UUID { requestID }

    static func make(
        request: SensitiveCommandRequest,
        proposal: DeviceCommandProposal
    ) -> ShellSensitiveCommandConfirmation {
        ShellSensitiveCommandConfirmation(
            requestID: request.id,
            title: proposal.confirmationTitle ?? proposal.summary,
            message: proposal.confirmationMessage ?? proposal.consequence ?? proposal.summary,
            actionTitle: proposal.confirmationActionTitle ?? "Confirm"
        )
    }
}

struct HiveScheduleOpenRequest: Identifiable, Equatable {
    var deviceID: DeviceID
    var entry: HiveScheduleEntry

    var id: String {
        "\(deviceID.rawValue)|\(entry.kind.rawValue)"
    }
}

enum DeviceDetailSheetAlert: Identifiable {
    case sensitive(ShellSensitiveCommandConfirmation)
    case automationDeletion(AutomationDeletionRequest)
    case sampleReadOnly

    var id: String {
        switch self {
        case .sensitive(let confirmation):
            return "sensitive.\(confirmation.requestID.uuidString)"
        case .automationDeletion(let request):
            return "automation-deletion.\(request.id.uuidString)"
        case .sampleReadOnly:
            return "sample-read-only"
        }
    }
}

/// iPadOS-15-safe shell host for the reusable F5 detail surface. The shell owns
/// sheet chrome, favourites, central sensitive-command confirmation and error
/// recovery; the embedded `DeviceDetailView` owns capability rendering and emits
/// committed proposals only.
struct DeviceDetailSheet: View {
    let detail: ShellDeviceDetailPresentation
    let actions: ShellActions
    let hiveScheduleCoordinator: HiveScheduleCoordinator?
    let ringMediaCoordinator: RingMediaCoordinator

    @Environment(\.presentationMode) private var presentationMode
    @Environment(\.sizeCategory) private var sizeCategory
    @State private var activeAlert: DeviceDetailSheetAlert?
    @State private var activeSchedule: HiveScheduleOpenRequest?
    @StateObject private var automationModel: DeviceAutomationModel

    init(
        detail: ShellDeviceDetailPresentation,
        actions: ShellActions,
        hiveScheduleCoordinator: HiveScheduleCoordinator?,
        ringMediaCoordinator: RingMediaCoordinator
    ) {
        self.detail = detail
        self.actions = actions
        self.hiveScheduleCoordinator = hiveScheduleCoordinator
        self.ringMediaCoordinator = ringMediaCoordinator
        // The model is sheet-scoped: automation rules are read on demand for
        // this device only and are never part of polling state. The resolver
        // goes back through ShellActions every time so reauthentication can
        // never strand writes on a replaced adapter.
        let deviceID = detail.id
        _automationModel = StateObject(wrappedValue: DeviceAutomationModel(
            deviceID: deviceID,
            resolveAdapter: { id in
                try await actions.automationAdapter(for: id)
            }
        ))
    }

    private static let favouriteFootnote = "Favourites are stored only in this app on this iPad. They do not sync to other devices."

    private var ringMediaContent: AnyView? {
        guard detail.device.supports(.camera) else { return nil }
        if ringMediaCoordinator.isEnabled,
           RingMediaEligibility.supportsSnapshot(device: detail.device, explicitIntegrationKind: detail.integrationKind)
               || RingMediaEligibility.supportsEventHistory(device: detail.device, explicitIntegrationKind: detail.integrationKind) {
            return AnyView(
                RingCameraMediaDetailView(
                    device: detail.device,
                    integrationKind: detail.integrationKind,
                    now: detail.now,
                    coordinator: ringMediaCoordinator
                )
            )
        }
        if detail.sampleNotice != nil, detail.integrationKind == .ring {
            return AnyView(
                VStack(alignment: .leading, spacing: Theme.Detail.controlGroupSpacing) {
                    RingSampleLiveStage(device: detail.device)
                    RingSampleCameraMediaNotice()
                }
            )
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            chrome
            DeviceDetailView(
                device: detail.device,
                roomName: detail.roomName,
                integrationKind: detail.integrationKind,
                events: detail.events,
                executionState: detail.executionState,
                now: detail.now,
                onPropose: { proposal in
                    submitProposal(proposal)
                },
                scheduleEntries: scheduleEntries,
                onOpenSchedule: scheduleEntries.isEmpty ? nil : { entry in
                    activeSchedule = HiveScheduleOpenRequest(deviceID: detail.device.id, entry: entry)
                },
                automation: automationModel.viewState,
                onAutomationIntent: { intent in
                    submitAutomationIntent(intent)
                },
                onPresentAutomationDeletion: { request in
                    activeAlert = .automationDeletion(request)
                },
                onRetryFailure: detail.commandFailure?.canRetry == true ? {
                    retryCommandFailure()
                } : nil,
                onDismissFailure: detail.commandFailure == nil ? nil : {
                    dismissCommandFailure()
                },
                additionalMediaContent: ringMediaContent
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.Colors.surface.color.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.detail")
        .alert(item: $activeAlert, content: makeAlert)
        .fullScreenCover(item: $activeSchedule) { request in
            if let hiveScheduleCoordinator {
                // Keep the entry selected by the owner. The forced schedule
                // load re-derives support/range/mode from fresh Hive data and
                // fails closed with actionable copy if that capability has
                // disappeared; leaving a blank cover here would trap the
                // dismissal path instead of making that state understandable.
                HiveScheduleEditorHost(
                    scheduleCoordinator: hiveScheduleCoordinator,
                    device: detail.device,
                    entry: request.entry,
                    close: {
                        activeSchedule = nil
                    }
                )
            } else {
                // `onOpenSchedule` is nil when no coordinator exists, so this
                // fallback should be unreachable. Keep it explicit rather
                // than allowing a future regression to present a blank,
                // inescapable full-screen cover.
                VStack(spacing: Theme.Spacing.sectionSpacing) {
                    Spacer()
                    Text("Hive schedules are unavailable in this shell.")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .multilineTextAlignment(.center)
                    Button("Done") {
                        activeSchedule = nil
                    }
                    .buttonStyle(.shellSecondary)
                    Spacer()
                }
                .padding(Theme.Detail.outerPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.Colors.surface.color.ignoresSafeArea())
                .accessibilityIdentifier("hiveSchedule.unavailableShell")
            }
        }
        .onAppear {
            loadAutomationIfSupported()
        }
        .onDisappear {
            automationModel.cancel()
            cancelUnconfirmedSensitiveRequest()
        }
    }

    /// The shell owns the integration/capability gate. Non-Hive devices,
    /// including Tapo TRVs with the same generic thermostat capability, never
    /// see this adapter-specific affordance. A Hive heating/TRV or hot-water
    /// capability is the only path in.
    private var scheduleEntries: [HiveScheduleEntry] {
        guard hiveScheduleCoordinator != nil else { return [] }
        return HiveScheduleEntryPlanner.entries(
            for: detail.device,
            integrationKind: detail.integrationKind
        )
    }

    private func loadAutomationIfSupported() {
        let automationKinds: Set<CapabilityKind> = [.deviceSchedule, .countdownTimer, .awayMode]
        guard detail.device.capabilities.contains(where: { automationKinds.contains($0.kind) }) else {
            return
        }
        automationModel.load()
    }

    private func submitAutomationIntent(_ intent: DeviceAutomationIntent) {
        // Refresh is a read and stays available in sample mode; writes are
        // blocked with the same explicit read-only answer as other controls.
        if case .refresh = intent {
            automationModel.perform(intent)
            return
        }
        guard !actions.isReadOnly else {
            activeAlert = .sampleReadOnly
            return
        }
        automationModel.perform(intent)
    }

    private var chrome: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            if TileGridLayout.isAccessibilityTextSize(sizeCategory) {
                VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                    doneButton
                    favouriteButton
                }
            } else {
                HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                    favouriteButton
                    Spacer(minLength: Theme.Spacing.controlRow)
                    doneButton
                }
            }

            Text(Self.favouriteFootnote)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            if let sampleNotice = detail.sampleNotice {
                Text(sampleNotice)
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("shell.detail.sampleNotice")
            }
        }
        .padding(.horizontal, Theme.Detail.outerPadding)
        .padding(.top, Theme.Spacing.controlRow)
        .padding(.bottom, Theme.Spacing.headerToContent)
        .background(Theme.Colors.surface.color)
    }

    private var doneButton: some View {
        Button("Done") {
            presentationMode.wrappedValue.dismiss()
        }
        .buttonStyle(.shellSecondary)
        .accessibilityIdentifier("shell.detail.done")
    }

    private var favouriteButton: some View {
        Button(detail.isFavourite ? "Remove favourite" : "Add favourite") {
            guard !actions.isReadOnly else {
                activeAlert = .sampleReadOnly
                return
            }
            _ = actions.toggleFavourite(detail.id)
        }
        .buttonStyle(.shellSecondary)
        .accessibilityIdentifier("shell.detail.favourite.\(detail.id.rawValue)")
    }

    private func submitProposal(_ proposal: DeviceCommandProposal) {
        guard !actions.isReadOnly else {
            activeAlert = .sampleReadOnly
            return
        }
        guard let outcome = actions.submitCommand(proposal.command, on: proposal.deviceID) else {
            // A nil outcome is the read-only action contract. Live shell actions
            // always return HomeStore's structured outcome.
            activeAlert = .sampleReadOnly
            return
        }
        presentConfirmationIfRequired(outcome: outcome, proposal: proposal)
    }

    private func retryCommandFailure() {
        guard let failure = detail.commandFailure else { return }
        let proposal = DeviceCommandProposalFactory.make(
            device: detail.device,
            command: failure.error.command
        )
        submitProposal(proposal)
    }

    private func dismissCommandFailure() {
        guard let failure = detail.commandFailure else { return }
        actions.clearCommandError(for: failure.error.key)
    }

    private func presentConfirmationIfRequired(
        outcome: CommandSubmissionOutcome,
        proposal: DeviceCommandProposal
    ) {
        guard case .confirmationRequired(let request) = outcome else { return }
        activeAlert = .sensitive(
            ShellSensitiveCommandConfirmation.make(request: request, proposal: proposal)
        )
    }

    private func makeAlert(_ alert: DeviceDetailSheetAlert) -> Alert {
        switch alert {
        case .sensitive(let confirmation):
            return Alert(
                title: Text(confirmation.title),
                message: Text(confirmation.message),
                primaryButton: .default(Text(confirmation.actionTitle)) {
                    activeAlert = nil
                    _ = actions.approveSensitiveCommand(id: confirmation.requestID)
                },
                secondaryButton: .cancel(Text("Cancel")) {
                    activeAlert = nil
                    _ = actions.cancelSensitiveCommand(id: confirmation.requestID)
                }
            )
        case .automationDeletion(let request):
            return Alert(
                title: Text(request.title),
                message: Text(request.message),
                primaryButton: .destructive(Text("Delete")) {
                    activeAlert = nil
                    switch request.kind {
                    case .scheduleRule(let id):
                        submitAutomationIntent(.removeScheduleRule(id: id))
                    case .awayModeRule(let id):
                        submitAutomationIntent(.removeAwayModeRule(id: id))
                    }
                },
                secondaryButton: .cancel()
            )
        case .sampleReadOnly:
            let notice = detail.sampleNotice ?? "Sample device data is read-only."
            return Alert(
                title: Text("Sample data is read-only"),
                message: Text("\(notice) No device command or favourite change was made."),
                dismissButton: .default(Text("OK"))
            )
        }
    }

    /// A sheet swipe or Done dismissal must never leave an unseen sensitive
    /// request able to execute later. Cancellation is the safe non-destructive
    /// interpretation: the user did not approve the exact visible action.
    private func cancelUnconfirmedSensitiveRequest() {
        guard case .sensitive(let confirmation) = activeAlert else { return }
        activeAlert = nil
        _ = actions.cancelSensitiveCommand(id: confirmation.requestID)
    }
}
