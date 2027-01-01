import SwiftUI
import HomeAppCore
import HomeCore

/// Reusable capability-driven device-detail surface.
///
/// This view is intentionally shell-agnostic: it receives immutable device
/// state, optional integration/event context and backend execution state, and
/// emits `DeviceCommandProposal` values. It never references `HomeStore`,
/// `HomeController`, adapter objects, authentication state or media helpers,
/// so a later shell PR can wire proposals through the central sensitive-command
/// gate without changing the component contract.
///
/// `now` is an input rather than a timer-owned ticking clock. A shell that
/// presents live data should pass a fresh value when state invalidation or a
/// parent-owned refresh re-composes the detail; this component deliberately
/// creates no per-control timers.
struct DeviceDetailView: View {
    let device: Device
    let roomName: String?
    let integrationKind: IntegrationKind?
    let events: [DeviceDetailEvent]
    let executionState: DeviceDetailExecutionState
    let formatters: DeviceDetailFormatters
    let availability: DeviceAvailability
    let now: Date
    let onPropose: (DeviceCommandProposal) -> Void
    /// Adapter-specific Hive schedule entries already filtered through the
    /// capability/integration boundary by the shell. They are values plus an
    /// explicit open intent; no adapter or coordinator crosses into the
    /// reusable detail component.
    let scheduleEntries: [HiveScheduleEntry]
    let onOpenSchedule: ((HiveScheduleEntry) -> Void)?
    /// On-demand device-local automation state (schedules, timers, away mode).
    /// Sections for those capabilities render only their capability-gated
    /// slice of this one snapshot. The value is shell-agnostic input exactly
    /// like `executionState`; intents flow out through `onAutomationIntent`.
    let automation: DeviceAutomationViewState
    let onAutomationIntent: (DeviceAutomationIntent) -> Void
    /// Deletion confirmations are emitted, not presented: the shell owns
    /// central sensitive-command confirmation and presents through its proven
    /// alert host. iPadOS 15 does not reliably present alerts attached to this
    /// view alongside the editor sheet — the confirmation never appears.
    let onPresentAutomationDeletion: (AutomationDeletionRequest) -> Void
    /// Shell-owned recovery affordances for the already-redacted failure copy.
    /// They are callbacks rather than backend access, preserving the component's
    /// shell-agnostic proposal/execution-state contract. A nil retry means the
    /// structured failure is not retryable.
    let onRetryFailure: (() -> Void)?
    let onDismissFailure: (() -> Void)?
    /// Shell-owned, adapter-free supplementary media presentation. The content
    /// is injected as a view so this reusable capability surface still has no
    /// knowledge of Ring helpers or media backends.
    let additionalMediaContent: AnyView?
    let footer: String?
    /// Incremented by the shell whenever an unconfirmed proposal must roll
    /// back (dismissed confirmation, abandoned sheet).
    let rollbackToken: Int
    @Environment(\.sizeCategory) private var sizeCategory

    @Environment(\.colorScheme) private var colorScheme
    /// Detail-root ownership of automation editor presentation. The `.sheet`
    /// is attached beside the scroll surface rather than inside it: iPadOS 15
    /// presents nested sheets whose modifier sits in scrolled content as an
    /// empty white window, so sections escalate drafts here instead.
    @State private var automationEditorDraft: AutomationEditorDraft?

    init(
        device: Device,
        roomName: String? = nil,
        integrationKind: IntegrationKind? = nil,
        events: [DeviceDetailEvent] = [],
        executionState: DeviceDetailExecutionState = .idle,
        formatters: DeviceDetailFormatters = .default,
        availability: DeviceAvailability = .current,
        now: Date = Date(),
        onPropose: @escaping (DeviceCommandProposal) -> Void,
        scheduleEntries: [HiveScheduleEntry] = [],
        onOpenSchedule: ((HiveScheduleEntry) -> Void)? = nil,
        automation: DeviceAutomationViewState = DeviceAutomationViewState(),
        onAutomationIntent: @escaping (DeviceAutomationIntent) -> Void = { _ in },
        onPresentAutomationDeletion: @escaping (AutomationDeletionRequest) -> Void = { _ in },
        onRetryFailure: (() -> Void)? = nil,
        onDismissFailure: (() -> Void)? = nil,
        additionalMediaContent: AnyView? = nil,
        footer: String? = nil,
        rollbackToken: Int = 0
    ) {
        self.device = device
        self.roomName = roomName
        self.integrationKind = integrationKind
        self.events = events
        self.executionState = executionState
        self.formatters = formatters
        self.availability = availability
        self.now = now
        self.onPropose = onPropose
        self.scheduleEntries = scheduleEntries
        self.onOpenSchedule = onOpenSchedule
        self.automation = automation
        self.onAutomationIntent = onAutomationIntent
        self.onPresentAutomationDeletion = onPresentAutomationDeletion
        self.onRetryFailure = onRetryFailure
        self.onDismissFailure = onDismissFailure
        self.additionalMediaContent = additionalMediaContent
        self.footer = footer
        self.rollbackToken = rollbackToken
    }

    private var sections: [DeviceDetailSectionPlan] {
        DeviceDetailSectionPlanner.plan(device: device)
    }

    private var automationSections: [DeviceDetailSectionPlan] {
        sections.filter { [.deviceSchedule, .countdownTimer, .awayMode].contains($0.kind) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.horizontalScreenMargin) {
                    header
                    availabilityBanner
                    if let failureCopy = executionState.failureCopy {
                        CommandFailureCopy(
                            copy: failureCopy,
                            retry: onRetryFailure,
                            dismiss: onDismissFailure
                        )
                    }
                    if let additionalMediaContent {
                        additionalMediaContent
                    }
                    if sections.isEmpty {
                        emptyCapabilitiesCopy
                    } else {
                        ForEach(sections) { section in
                            if section.id == automationSections.first?.id, automationSections.count > 1 {
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeCategory.isAccessibilityCategory ? 280 : 140),
                                                             spacing: Theme.Spacing.controlRow)]) {
                                    ForEach(automationSections) { target in
                                        Button {
                                            proxy.scrollTo("control.\(target.id)", anchor: .top)
                                        } label: {
                                            Text(target.title)
                                                .fixedSize(horizontal: false, vertical: true)
                                                .frame(maxWidth: .infinity)
                                        }
                                        .buttonStyle(.homeosDetail(.normal))
                                        .accessibilityIdentifier("deviceDetail.jump.\(target.id)")
                                        .accessibilityHint("Scroll to \(target.title)")
                                    }
                                }
                                .padding(.bottom, Theme.Spacing.controlRow)
                            }
                            DeviceDetailSectionView(
                                device: device,
                                plan: section,
                                integrationKind: integrationKind,
                                events: events,
                                executionState: executionState,
                                formatters: formatters,
                                now: now,
                                onPropose: onPropose,
                                scheduleEntry: section.kind == .thermostat
                                    ? scheduleEntries.first { $0.kind == .heating }
                                    : (section.kind == .hotWater ? scheduleEntries.first { $0.kind == .hotWater } : nil),
                                onOpenSchedule: onOpenSchedule,
                                automation: automation,
                                onAutomationIntent: onAutomationIntent,
                                onPresentAutomationEditor: { draft in
                                    automationEditorDraft = draft
                                },
                                onPresentAutomationDeletion: onPresentAutomationDeletion,
                                rollbackToken: rollbackToken
                            )
                            .disabled(!availability.canControl)
                            .id("control.\(section.id)")
                        }
                    }
                    if let footer {
                        Text(footer)
                            .font(.footnote)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(Theme.Detail.outerPadding)
                .padding(.bottom, Theme.Spacing.sectionSpacing)
                .background(ImmediateScrollTouches())
            }
        }
        .padding(.bottom, Theme.Spacing.horizontalScreenMargin)
        .accessibilityIdentifier("deviceDetail.scroll")
        // Local draft state (colour/boost/hot-water adjustments) belongs to
        // this device identity. If a future shell reuses the same detail view
        // structural position for another device, SwiftUI must recreate those
        // drafts rather than carry a previous device's uncommitted values.
        .id(device.id)
        .accessibilityElement(children: .contain)
        .sheet(item: $automationEditorDraft) { presentation in
            automationEditor(presentation)
        }

    }

    /// The hoisted automation editor. Save commits exactly one intent and
    /// dismisses; cancel dismisses without side effects. The write boundary
    /// itself lives in the shell's intent handling — sample mode fails closed
    /// there, not in the editor.
    @ViewBuilder
    private func automationEditor(_ presentation: AutomationEditorDraft) -> some View {
        switch presentation.kind {
        case .schedule(let draft):
            ScheduleRuleEditorView(
                draft: draft,
                onSave: { rule in
                    automationEditorDraft = nil
                    onAutomationIntent(.saveScheduleRule(rule))
                },
                onCancel: {
                    automationEditorDraft = nil
                }
            )
        case .countdown(let replacesActiveTimer):
            CountdownTimerEditorView(
                replacesActiveTimer: replacesActiveTimer,
                onSave: { draft in
                    automationEditorDraft = nil
                    onAutomationIntent(.replaceCountdownTimer(delaySeconds: draft.delaySeconds, turnOn: draft.turnOn))
                },
                onCancel: {
                    automationEditorDraft = nil
                }
            )
        case .awayMode(let draft):
            AwayModeRuleEditorView(
                draft: draft,
                onSave: { rule in
                    automationEditorDraft = nil
                    onAutomationIntent(.saveAwayModeRule(rule))
                },
                onCancel: {
                    automationEditorDraft = nil
                }
            )
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: primarySymbol.name(isActive: primarySymbolIsActive))
                .font(.system(size: Theme.Detail.symbolSize))
                .foregroundColor(accentColor.color)
                .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                .background(Circle().fill(accentColor.color.opacity(0.12)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                Text(device.name)
                    .font(.title2)
                    .fontWeight(.semibold)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = headerSubtitle {
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var primarySymbol: SymbolSpec {
        DeviceDetailSectionPlanner.primarySymbolSpec(device: device)
    }

    private var primarySymbolIsActive: Bool {
        if let power = DeviceStateReader.bool(device, .power) { return power }
        if DeviceStateReader.heatingAction(device) == .heating { return true }
        if DeviceStateReader.bool(device, .cameraLightOn) == true { return true }
        if DeviceStateReader.bool(device, .sirenActive) == true { return true }
        return false
    }

    private var accentColor: SRGBColor {
        let accent: Theme.CategoryAccent
        switch DeviceDetailSectionPlanner.category(for: device) {
        case .lights: accent = Theme.Accents.lights
        case .climateHeating: accent = Theme.Accents.climateHeating
        case .securityCamera: accent = Theme.Accents.securityCamera
        case .plugs: accent = Theme.Accents.plugs
        case .neutral: accent = Theme.Accents.neutral
        }
        return ThemeAppearance(colorScheme: colorScheme) == .dark ? accent.onDarkSurface : accent.onLightSurface
    }

    private var headerSubtitle: String? {
        var parts: [String] = []
        if let roomName, !roomName.isEmpty {
            parts.append(roomName)
        }
        if let model = device.model, !model.isEmpty {
            parts.append(model)
        }
        guard !parts.isEmpty else { return nil }
        return parts.joined(separator: " · ")
    }

    private var unifiedAvailabilityPresentation: DeviceAvailabilityPresentation {
        let age = DeviceDetailPresentation.coarseAge(from: device.state.updatedAt, to: now)
        switch availability {
        case .current:
            return DeviceDetailPresentation.availability(device: device, now: now)
        case .offline:
            return DeviceAvailabilityPresentation(
                level: .offline,
                title: "Offline",
                detail: "Controls are unavailable while \(device.name) is offline. Last update \(age).",
                symbolName: SymbolCatalog.status.connectivityOffline.activeName
            )
        case .stale:
            return DeviceAvailabilityPresentation(
                level: .stale,
                title: "May be stale",
                detail: "Last updated \(age). Controls stay unavailable until a fresh value arrives.",
                symbolName: SymbolCatalog.status.staleHistoryDelayed.activeName
            )
        case .unknown:
            return DeviceAvailabilityPresentation(
                level: .unknown,
                title: "Availability unknown",
                detail: "Controls stay unavailable until \(device.name) reports a confirmed connection.",
                symbolName: SymbolCatalog.status.unknownFallback.activeName
            )
        case .unsupported:
            return DeviceAvailabilityPresentation(
                level: .unknown,
                title: "Unsupported integration",
                detail: "This integration or device is not supported by HOMEos.",
                symbolName: SymbolCatalog.status.criticalUnsupported.activeName
            )
        }
    }

    private var availabilityBanner: some View {
        let availability = unifiedAvailabilityPresentation
        return HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: availability.symbolName)
                .font(.title3)
                .foregroundColor(availabilitySymbolColor(for: availability.level).color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text(availability.title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text(availability.detail)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func availabilitySymbolColor(for level: DeviceAvailabilityPresentation.Level) -> DynamicColorValue {
        switch level {
        case .online:
            return Theme.StateColors.success
        case .degraded, .stale:
            return Theme.StateColors.warning
        case .offline, .unknown:
            return Theme.StateColors.offlineStale
        }
    }

    private var emptyCapabilitiesCopy: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: SymbolCatalog.status.information.activeName)
                .font(.title3)
                .foregroundColor(Theme.StateColors.offlineStale.color)
            Text(emptyCapabilitiesText)
                .font(.body)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("detail.unsupportedNotice")
    }

    private var emptyCapabilitiesText: String {
        guard let reason = device.metadata[Device.unsupportedReasonKey], !reason.isEmpty else {
            return "No capabilities are reported for this device. HOMEos can’t show controls or sensor state until the integration reports them."
        }
        return "\(reason) HOMEos found it on your network and lists it here, but shows no controls or state for it."
    }
}
