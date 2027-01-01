import SwiftUI
import HomeCore
import UIKit

private enum HiveScheduleEditorAlert: Identifiable {
    case replacement(HiveScheduleReplacementConfirmation)
    case discardUnsavedChanges

    var id: String {
        switch self {
        case .replacement(let confirmation):
            return "replacement.\(confirmation.id.uuidString)"
        case .discardUnsavedChanges:
            return "discard-unsaved-changes"
        }
    }
}

/// Creates one editor session for one full-screen schedule presentation.
/// `@StateObject` keeps the reducer/backend session stable while SwiftUI
/// recreates rows; closing the surface discards the session rather than
/// leaving a hidden draft able to execute later.
struct HiveScheduleEditorHost: View {
    @StateObject private var editor: HiveScheduleEditorCoordinator
    private let close: () -> Void

    init(
        scheduleCoordinator: HiveScheduleCoordinator,
        device: Device,
        entry: HiveScheduleEntry,
        close: @escaping () -> Void
    ) {
        _editor = StateObject(wrappedValue: scheduleCoordinator.makeEditor(device: device, entry: entry))
        self.close = close
    }

    var body: some View {
        HiveScheduleEditorView(coordinator: editor, close: close)
    }
}

/// iPadOS-15-safe full-week Hive schedule viewer/editor. The view renders only
/// precomputed rows and coordinator state. It performs no adapter access,
/// backend formatting, sorting, timers or continuous animation.
struct HiveScheduleEditorView: View {
    @ObservedObject var coordinator: HiveScheduleEditorCoordinator
    let close: () -> Void

    @Environment(\.sizeCategory) private var sizeCategory
    @State private var activeAlert: HiveScheduleEditorAlert?

    private var usesCompactLayout: Bool {
        TileGridLayout.isAccessibilityTextSize(sizeCategory)
    }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                chrome
                content(availableWidth: max(0, geometry.size.width - Theme.Detail.outerPadding * 2))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(HiveScheduleEditorBackground())
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.editor")
        .task {
            await coordinator.load()
        }
        .onChange(of: coordinator.state.saveState) { saveState in
            announceSaveState(saveState)
        }
        .interactiveDismissDisabled(coordinator.state.isSaving || coordinator.state.isDirty)
        .alert(item: $activeAlert, content: makeAlert)
    }

    private var chrome: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            if usesCompactLayout {
                VStack(alignment: .leading, spacing: Theme.Spacing.adjacentControlSeparation) {
                    doneButton
                    titleBlock
                }
            } else {
                HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                    titleBlock
                    Spacer(minLength: Theme.Spacing.controlRow)
                    doneButton
                }
            }

            if let readOnlyCopy = coordinator.readOnlyBannerCopy {
                Label(readOnlyCopy, systemImage: SymbolCatalog.status.information.activeName)
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(readOnlyCopy)
                    .accessibilityIdentifier("hiveSchedule.readOnlyNotice")
            }
        }
        .padding(.horizontal, Theme.Detail.outerPadding)
        .padding(.top, Theme.Spacing.controlRow)
        .padding(.bottom, Theme.Spacing.headerToContent)
        .background(Theme.Colors.surface.color)
    }

    private var titleBlock: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
            Text(coordinator.state.kind == .heating ? "Weekly heating schedule" : "Weekly hot-water schedule")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text(coordinator.state.deviceName)
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var doneButton: some View {
        Button("Done") {
            requestClose()
        }
        .buttonStyle(.shellSecondary)
        .disabled(coordinator.state.isSaving)
        .accessibilityIdentifier("hiveSchedule.done")
    }

    @ViewBuilder
    private func content(availableWidth: CGFloat) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                switch coordinator.state.loadState {
                case .idle, .loading:
                    HiveScheduleLoadingView()
                case .failed(let failure):
                    HiveScheduleLoadFailureView(failure: failure) {
                        Task {
                            await coordinator.load()
                        }
                    }
                case .loaded:
                    loadedContent(availableWidth: availableWidth)
                }
            }
            .padding(Theme.Detail.outerPadding)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(ImmediateScrollTouches())
    }

    @ViewBuilder
    private func loadedContent(availableWidth: CGFloat) -> some View {
        // Primary schedule actions sit above the facts and the 7-day list so
        // they are reachable without scrolling past the whole week.
        if coordinator.state.editorMode == .viewing {
            scheduleActions
        }

        if let presentation = coordinator.state.originalPresentation {
            HiveScheduleFactsView(presentation: presentation)
        }

        switch coordinator.state.saveState {
        case .idle:
            EmptyView()
        case .saving:
            HiveScheduleStatusBanner(
                title: "Replacing schedule…",
                message: "HOMEos is writing the whole week, then re-reading it from Hive and requiring an exact match.",
                symbolName: SymbolCatalog.status.staleHistoryDelayed.activeName,
                tone: .neutral
            )
        case .succeeded(let message):
            HiveScheduleStatusBanner(
                title: "Schedule replaced",
                message: message,
                symbolName: SymbolCatalog.status.readySuccess.activeName,
                tone: .success
            )
        case .failed(let failure):
            HiveScheduleSaveFailureView(failure: failure) {
                if let confirmation = coordinator.retryAfterSaveFailure() {
                    activeAlert = .replacement(confirmation)
                }
            }
        }

        switch coordinator.state.editorMode {
        case .viewing:
            viewingContent
        case .editing:
            HiveScheduleEditingView(
                coordinator: coordinator,
                compactLayout: usesCompactLayout || availableWidth < 540
            )
        case .reviewing:
            HiveScheduleReviewView(
                coordinator: coordinator,
                requestConfirmation: { confirmation in
                    activeAlert = .replacement(confirmation)
                }
            )
        }
    }

    private var viewingContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
            if let progression = coordinator.state.originalPresentation?.progression {
                HiveScheduleProgressionView(progression: progression)
            }

            if let presentation = coordinator.state.originalPresentation {
                HiveScheduleWeekView(presentation: presentation)
            }
        }
    }

    @ViewBuilder
    private var scheduleActions: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if coordinator.state.readOnly {
                Text("Editing is unavailable because this sample schedule is read-only.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Button {
                    coordinator.startEditing()
                } label: {
                    DeviceDetailButtonLabel("Edit week", systemName: nil)
                }
                .buttonStyle(.homeosDetail(.primary))
                .disabled(coordinator.state.isSaving)
                .accessibilityIdentifier("hiveSchedule.edit")

                Button {
                    Task {
                        await coordinator.load()
                    }
                } label: {
                    DeviceDetailButtonLabel("Reload latest schedule", systemName: SymbolCatalog.status.refresh.activeName)
                }
                .buttonStyle(.homeosDetail(.normal))
                .disabled(coordinator.state.isSaving)
                .accessibilityIdentifier("hiveSchedule.reload")
            }
        }
    }

    private func requestClose() {
        guard !coordinator.state.isSaving else { return }
        if coordinator.state.isDirty {
            activeAlert = .discardUnsavedChanges
        } else {
            close()
        }
    }

    /// Save banners are inserted rather than merely changing an already-focused
    /// control, so VoiceOver needs an explicit concise announcement. The full
    /// recovery copy remains visible in the banner; this announcement avoids
    /// reading a long error message automatically.
    private func announceSaveState(_ saveState: HiveScheduleSaveState) {
        let announcement: String?
        switch saveState {
        case .idle:
            announcement = nil
        case .saving:
            announcement = "Replacing schedule. Waiting for exact Hive verification."
        case .succeeded(let message):
            announcement = message
        case .failed(let failure):
            announcement = "\(failure.title). Review remains visible."
        }
        if let announcement {
            UIAccessibility.post(notification: .announcement, argument: announcement)
        }
    }

    private func makeAlert(_ alert: HiveScheduleEditorAlert) -> Alert {
        switch alert {
        case .replacement(let confirmation):
            return Alert(
                title: Text(confirmation.title),
                message: Text(confirmation.message),
                primaryButton: .destructive(Text(confirmation.actionTitle)) {
                    activeAlert = nil
                    Task {
                        await coordinator.confirmReplacement(id: confirmation.id)
                    }
                },
                secondaryButton: .cancel(Text("Cancel")) {
                    activeAlert = nil
                    coordinator.cancelReplacementConfirmation(id: confirmation.id)
                }
            )
        case .discardUnsavedChanges:
            let message: String
            if case .failed(let failure) = coordinator.state.saveState {
                message = "This edited replacement was not confirmed in Hive. \(failure.writeOutcomeCopy) Discarding this draft is local only and does not undo or change Hive."
            } else {
                message = "Your edited replacement has not been sent to Hive in this session. Discarding is local only and does not change Hive."
            }
            return Alert(
                title: Text("Discard schedule changes?"),
                message: Text(message),
                primaryButton: .destructive(Text("Discard changes")) {
                    activeAlert = nil
                    coordinator.discardDraftChanges()
                    close()
                },
                secondaryButton: .cancel(Text("Keep editing")) {
                    activeAlert = nil
                }
            )
        }
    }
}

// MARK: - Loading and failure surfaces

/// Full-screen schedule surfaces count as detail-sheet backgrounds in the
/// design system: one regular material layer when transparency is allowed,
/// replaced by the opaque surface token for Reduce Transparency or Increase
/// Contrast. Day groups inside the editor use strokes/text only and never nest
/// another material layer.
private struct HiveScheduleEditorBackground: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        if reduceTransparency || DeviceDetailAccessibility.isIncreasedContrast(colorSchemeContrast) {
            Theme.Colors.surface.color.ignoresSafeArea()
        } else {
            Rectangle()
                .fill(.regularMaterial)
                .ignoresSafeArea()
        }
    }
}

private struct HiveScheduleLoadingView: View {
    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: SymbolCatalog.status.staleHistoryDelayed.activeName)
                .font(.title3)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text("Loading schedule…")
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text("HOMEos is checking the latest schedule before showing the week. No slots are invented while this check is in progress.")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("hiveSchedule.loading")
    }
}

private struct HiveScheduleLoadFailureView: View {
    let failure: HiveScheduleLoadFailurePresentation
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HiveScheduleStatusBanner(
                title: failure.title,
                message: failure.message,
                symbolName: failure.kind == .unsupported
                    ? SymbolCatalog.status.criticalUnsupported.activeName
                    : SymbolCatalog.status.warningDegraded.activeName,
                tone: failure.kind == .unsupported ? .critical : .warning
            )
            if failure.canRetry {
                Button {
                    retry()
                } label: {
                    DeviceDetailButtonLabel("Try again", systemName: SymbolCatalog.status.refresh.activeName)
                }
                .buttonStyle(.homeosDetail(.normal))
                .accessibilityIdentifier("hiveSchedule.loadRetry")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.loadFailure")
    }
}

private struct HiveScheduleSaveFailureView: View {
    let failure: HiveScheduleSaveFailurePresentation
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            HiveScheduleStatusBanner(
                title: failure.title,
                message: failure.message,
                symbolName: SymbolCatalog.status.warningDegraded.activeName,
                tone: .warning
            )
            Button {
                retry()
            } label: {
                DeviceDetailButtonLabel("Review and try again", systemName: SymbolCatalog.status.refresh.activeName)
            }
            .buttonStyle(.homeosDetail(.normal))
            .accessibilityIdentifier("hiveSchedule.saveRetry")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("hiveSchedule.saveFailure")
    }
}

private enum HiveScheduleStatusTone {
    case neutral
    case success
    case warning
    case critical

    var color: DynamicColorValue {
        switch self {
        case .neutral: return Theme.StateColors.offlineStale
        case .success: return Theme.StateColors.success
        case .warning: return Theme.StateColors.warning
        case .critical: return Theme.StateColors.critical
        }
    }
}

private struct HiveScheduleStatusBanner: View {
    let title: String
    let message: String
    let symbolName: String
    let tone: HiveScheduleStatusTone

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: symbolName)
                .font(.title3)
                .foregroundColor(tone.color.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text(title)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}
