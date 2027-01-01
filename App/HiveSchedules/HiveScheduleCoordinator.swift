import Foundation
import HomeCore

struct HiveScheduleLoadFailurePresentation: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case unsupported
        case malformed
        case authenticationRequired
        case deviceUnavailable
        case serviceUnavailable
    }

    var kind: Kind
    var title: String
    var message: String
    var canRetry: Bool
}

struct HiveScheduleSaveFailurePresentation: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case verificationFailed
        case validationRejected
        case conflict
        case authenticationRequired
        case deviceUnavailable
        case serviceUnavailable
    }

    var kind: Kind
    var title: String
    var message: String

    /// Short outcome copy for local discard confirmations. The visible failure
    /// banner already carries recovery detail; this sentence must not turn a
    /// known pre-write validation/availability failure into false uncertainty,
    /// nor turn an uncertain network/write outcome into false reassurance.
    var writeOutcomeCopy: String {
        switch kind {
        case .verificationFailed:
            return "Hive did not store the exact reviewed replacement, but the attempted write may still have changed the schedule."
        case .validationRejected, .deviceUnavailable, .conflict:
            return "The failed replacement was not sent to Hive."
        case .authenticationRequired, .serviceUnavailable:
            return "Hive may or may not have applied the attempted write."
        }
    }
}

enum HiveScheduleSaveState: Equatable, Sendable {
    case idle
    case saving
    case succeeded(message: String)
    case failed(HiveScheduleSaveFailurePresentation)

    var isSaving: Bool {
        if case .saving = self { return true }
        return false
    }
}

enum HiveScheduleEditorMode: String, Equatable, Sendable {
    case viewing
    case editing
    case reviewing
}

enum HiveScheduleEditorLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed(HiveScheduleLoadFailurePresentation)
}

struct HiveScheduleEditorState: Equatable, Sendable {
    var deviceName: String
    var kind: HiveScheduleKind
    var modeContext: HiveScheduleModeContext
    var readOnly: Bool
    var loadState: HiveScheduleEditorLoadState = .idle
    var originalSchedule: HiveWeeklySchedule?
    var originalPresentation: HiveSchedulePresentation?
    var draft: HiveScheduleEditorDraft?
    var draftPresentation: HiveScheduleDraftPresentation?
    var validationIssues: [HiveScheduleValidationIssuePresentation] = []
    var selectedDay: HiveScheduleDay = .monday
    var editorMode: HiveScheduleEditorMode = .viewing
    var reviewPresentation: HiveScheduleReviewPresentation?
    var replacementConfirmation: HiveScheduleReplacementConfirmation?
    var saveState: HiveScheduleSaveState = .idle
    var loadedAt: Date?

    var isLoading: Bool {
        loadState == .loading
    }

    var isSaving: Bool {
        saveState.isSaving
    }

    var isDirty: Bool {
        guard let draft, let originalSchedule else { return false }
        return HiveScheduleEditingReducer.isDirty(draft: draft, original: originalSchedule)
    }

    var hasCompleteDraft: Bool {
        draft != nil && validationIssues.isEmpty
    }
}

enum HiveScheduleErrorCopy {
    static func loadFailure(for error: Error, scheduleKind: HiveScheduleKind) -> HiveScheduleLoadFailurePresentation {
        let noun = scheduleKind == .heating ? "heating" : "hot-water"
        if let coreError = error as? HomeCoreError {
            switch coreError {
            case .unsupported:
                return HiveScheduleLoadFailurePresentation(
                    kind: .unsupported,
                    title: "Schedule not reported",
                    message: "Hive doesn’t report a \(noun) schedule for this device, so there is nothing safe to inspect or replace here. HOMEos won’t invent a week or show partial slots as complete. If this device should support schedules, refresh Hive from Integrations and reopen this page.",
                    canRetry: false
                )
            case .notConfigured, .authenticationRequired, .authenticationFailed:
                return HiveScheduleLoadFailurePresentation(
                    kind: .authenticationRequired,
                    title: "Sign in required",
                    message: "Sign in to Hive from Integrations, then try loading the \(noun) schedule again.",
                    canRetry: true
                )
            case .deviceUnavailable:
                return HiveScheduleLoadFailurePresentation(
                    kind: .deviceUnavailable,
                    title: "Device unavailable",
                    message: "Hive reports this device as unavailable. Check the device and Hive hub or cloud connection, then try again.",
                    canRetry: true
                )
            case .network, .timeout, .commandRejected, .persistence:
                return serviceLoadFailure(noun: noun)
            case .invalidResponse:
                return malformedLoadFailure(noun: noun)
            }
        }

        if error is HiveScheduleValidationError || error is CommandValidationError {
            return malformedLoadFailure(noun: noun)
        }

        let description = String(describing: error).lowercased()
        if description.contains("reauthentication") || description.contains("token was rejected") || description.contains("credentials are missing") {
            return HiveScheduleLoadFailurePresentation(
                kind: .authenticationRequired,
                title: "Sign in required",
                message: "Sign in to Hive from Integrations, then try loading the \(noun) schedule again.",
                canRetry: true
            )
        }
        if description.contains("invalid hive response") || description.contains("schedule is missing") || description.contains("schedule slot") || description.contains("emptyday") {
            return malformedLoadFailure(noun: noun)
        }
        if description.contains("does not expose") || description.contains("unsupported") {
            return HiveScheduleLoadFailurePresentation(
                kind: .unsupported,
                title: "Schedule not reported",
                message: "Hive doesn’t report a \(noun) schedule for this device, so there is nothing safe to inspect or replace here. HOMEos won’t invent a week or show partial slots as complete. If this device should support schedules, refresh Hive from Integrations and reopen this page.",
                canRetry: false
            )
        }
        return serviceLoadFailure(noun: noun)
    }

    static func saveFailure(for error: Error) -> HiveScheduleSaveFailurePresentation {
        let description = String(describing: error).lowercased()
        if error is HiveScheduleConflictError || description.contains("changed since editing began") {
            return HiveScheduleSaveFailurePresentation(
                kind: .conflict,
                title: "Schedule changed in Hive",
                message: "Hive changed this schedule after you started editing, so HOMEos did not send the replacement and did not overwrite the newer week. Reload the schedule from Hive, review your changes against the new week, and try again."
            )
        }
        if description.contains("verification did not match") || description.contains("accepted the schedule write") {
            return HiveScheduleSaveFailurePresentation(
                kind: .verificationFailed,
                title: "Hive didn’t confirm the replacement",
                message: "Hive did not store the exact reviewed week, so HOMEos is not claiming success. The last confirmed schedule remains visible below; check the device in Hive before reviewing and trying again."
            )
        }
        if error is HiveScheduleValidationError || error is CommandValidationError {
            return HiveScheduleSaveFailurePresentation(
                kind: .validationRejected,
                title: "Schedule invalid",
                message: "HOMEos validated the reviewed week before writing and found it invalid, so the replacement was not sent. Adjust the draft, review all seven days again, and try once more."
            )
        }
        if let coreError = error as? HomeCoreError {
            switch coreError {
            case .notConfigured, .authenticationRequired, .authenticationFailed:
                return HiveScheduleSaveFailurePresentation(
                    kind: .authenticationRequired,
                    title: "Sign in required",
                    message: "HOMEos couldn’t confirm the replacement because Hive needs sign-in. Hive may or may not have applied the write before sign-in failed. The last confirmed schedule remains visible below; check Hive, then review and try again."
                )
            case .deviceUnavailable:
                return HiveScheduleSaveFailurePresentation(
                    kind: .deviceUnavailable,
                    title: "Device unavailable",
                    message: "A fresh Hive check reports the device as unavailable, so HOMEos did not send the replacement. The last confirmed schedule remains visible below. Check the device, then review and try again."
                )
            case .unsupported:
                return HiveScheduleSaveFailurePresentation(
                    kind: .validationRejected,
                    title: "Schedule unsupported",
                    message: "A fresh Hive check did not report this schedule on the device, so HOMEos did not send the replacement. The last confirmed schedule remains visible below. Refresh Hive or reopen the device before trying again."
                )
            case .commandRejected, .invalidResponse:
                return HiveScheduleSaveFailurePresentation(
                    kind: .serviceUnavailable,
                    title: "Couldn’t confirm replacement",
                    message: "Hive’s response did not confirm whether the exact replacement was stored. Hive may or may not have applied it. The last confirmed schedule remains visible below; check the device in Hive, then review and try again."
                )
            case .network, .timeout, .persistence:
                break
            }
        }
        if description.contains("reauthentication") || description.contains("token was rejected") || description.contains("credentials are missing") {
            return HiveScheduleSaveFailurePresentation(
                kind: .authenticationRequired,
                title: "Sign in required",
                message: "HOMEos couldn’t confirm the replacement because Hive needs sign-in. Hive may or may not have applied the write before sign-in failed. The last confirmed schedule remains visible below; check Hive, then review and try again."
            )
        }
        return HiveScheduleSaveFailurePresentation(
            kind: .serviceUnavailable,
            title: "Couldn’t confirm replacement",
            message: "HOMEos couldn’t reach Hive or confirm whether the exact replacement was stored. Hive may or may not have applied it. The last confirmed schedule remains visible below; check the device in Hive, then review and try again."
        )
    }

    private static func malformedLoadFailure(noun: String) -> HiveScheduleLoadFailurePresentation {
        HiveScheduleLoadFailurePresentation(
            kind: .malformed,
            title: "Schedule incomplete",
            message: "Hive reported an incomplete or malformed \(noun) schedule. HOMEos won’t guess missing days or edit it as though the full week were known.",
            canRetry: true
        )
    }

    private static func serviceLoadFailure(noun: String) -> HiveScheduleLoadFailurePresentation {
        HiveScheduleLoadFailurePresentation(
            kind: .serviceUnavailable,
            title: "Couldn’t load schedule",
            message: "HOMEos couldn’t check the latest \(noun) schedule with Hive. No week is shown rather than using unverified or invented slots. Check the connection, then try again.",
            canRetry: true
        )
    }
}

/// Factory-level coordinator retained by the app shell. It owns the narrow
/// backend implementation but no mutable editor drafts; each full-screen
/// schedule surface receives a fresh editor coordinator, so hidden stale
/// replacement drafts cannot survive dismissal.
@MainActor
final class HiveScheduleCoordinator {
    private let backend: any HiveScheduleBackend
    let readOnly: Bool
    let readOnlyNotice: String?
    let dateProvider: () -> Date
    let locale: Locale
    let stateProvenanceCopy: String

    init(
        backend: any HiveScheduleBackend,
        readOnly: Bool = false,
        readOnlyNotice: String? = nil,
        dateProvider: @escaping () -> Date = Date.init,
        locale: Locale = .current,
        stateProvenanceCopy: String = "Hive cloud state is poll-derived, not realtime."
    ) {
        self.backend = backend
        self.readOnly = readOnly
        self.readOnlyNotice = readOnlyNotice
        self.dateProvider = dateProvider
        self.locale = locale
        self.stateProvenanceCopy = stateProvenanceCopy
    }

    func makeEditor(device: Device, entry: HiveScheduleEntry) -> HiveScheduleEditorCoordinator {
        HiveScheduleEditorCoordinator(
            backend: backend,
            device: device,
            entry: entry,
            readOnly: readOnly,
            readOnlyNotice: readOnlyNotice,
            dateProvider: dateProvider,
            locale: locale,
            stateProvenanceCopy: stateProvenanceCopy
        )
    }
}

/// One explicit user-opened schedule session. The object is the only app-side
/// writer to the injected narrow backend; SwiftUI views send intents here and
/// never see the adapter cast or backend object.
@MainActor
final class HiveScheduleEditorCoordinator: ObservableObject {
    @Published private(set) var state: HiveScheduleEditorState

    private let backend: any HiveScheduleBackend
    private let device: Device
    private var entry: HiveScheduleEntry
    private let dateProvider: () -> Date
    private let locale: Locale
    private let readOnlyNotice: String?
    private let stateProvenanceCopy: String
    private var loadGeneration: UInt64 = 0
    private var saveGeneration: UInt64 = 0

    init(
        backend: any HiveScheduleBackend,
        device: Device,
        entry: HiveScheduleEntry,
        readOnly: Bool = false,
        readOnlyNotice: String? = nil,
        dateProvider: @escaping () -> Date = Date.init,
        locale: Locale = .current,
        stateProvenanceCopy: String = "Hive cloud state is poll-derived, not realtime."
    ) {
        self.backend = backend
        self.device = device
        self.entry = entry
        self.dateProvider = dateProvider
        self.locale = locale
        self.readOnlyNotice = readOnlyNotice
        self.stateProvenanceCopy = stateProvenanceCopy
        self.state = HiveScheduleEditorState(
            deviceName: device.name,
            kind: entry.kind,
            modeContext: HiveScheduleModeContext.make(device: device, kind: entry.kind),
            readOnly: readOnly
        )
    }

    var readOnlyBannerCopy: String? {
        readOnlyNotice
    }

    // MARK: - Explicit loading

    func load() async {
        // A fresh explicit check may supersede a slow earlier check. The
        // generation guard below makes the older completion inert instead of
        // letting it overwrite newer confirmed truth.
        guard !state.isSaving else { return }
        loadGeneration &+= 1
        let generation = loadGeneration
        saveGeneration &+= 1
        state.loadState = .loading
        state.saveState = .idle
        state.replacementConfirmation = nil
        state.reviewPresentation = nil
        do {
            let result = try await backend.loadSchedule(device: device, kind: entry.kind)
            guard generation == loadGeneration else { return }
            guard result.schedule.kind == entry.kind else {
                state.loadState = .failed(HiveScheduleLoadFailurePresentation(
                    kind: .malformed,
                    title: "Schedule incomplete",
                    message: "Hive returned the wrong schedule type. HOMEos won’t edit it as though it were the requested week.",
                    canRetry: true
                ))
                return
            }
            guard let refreshedEntry = HiveScheduleEntryPlanner.entry(
                for: result.device,
                integrationKind: .hive,
                kind: entry.kind
            ) else {
                state.originalSchedule = nil
                state.originalPresentation = nil
                state.draft = nil
                state.draftPresentation = nil
                state.validationIssues = []
                state.loadState = .failed(HiveScheduleLoadFailurePresentation(
                    kind: .malformed,
                    title: "Device data incomplete",
                    message: "Hive reported a schedule but did not report the matching heating or hot-water capability needed to present its mode and safe editing range. HOMEos won’t infer that missing device context. Refresh Hive from Integrations, then reopen this page.",
                    canRetry: true
                ))
                return
            }
            installLoadedSchedule(result.schedule, refreshedDevice: result.device, refreshedEntry: refreshedEntry)
        } catch {
            guard generation == loadGeneration else { return }
            if error is CancellationError { return }
            state.originalSchedule = nil
            state.originalPresentation = nil
            state.draft = nil
            state.draftPresentation = nil
            state.validationIssues = []
            state.loadState = .failed(HiveScheduleErrorCopy.loadFailure(for: error, scheduleKind: entry.kind))
        }
    }

    private func installLoadedSchedule(
        _ schedule: HiveWeeklySchedule,
        refreshedDevice: Device? = nil,
        refreshedEntry: HiveScheduleEntry? = nil
    ) {
        if let refreshedDevice {
            // Mode and range context are re-derived from the post-refresh
            // device rather than leaving the detail sheet's older snapshot
            // labelled as current truth. If the capability itself is absent,
            // loading fails before this point rather than silently inventing
            // the product's safe heating range.
            state.deviceName = refreshedDevice.name
            state.modeContext = HiveScheduleModeContext.make(device: refreshedDevice, kind: entry.kind)
        }
        if let refreshedEntry {
            entry = refreshedEntry
        }
        let now = dateProvider()
        state.originalSchedule = schedule
        state.originalPresentation = HiveSchedulePresentationFactory.makePresentation(
            schedule: schedule,
            modeContext: state.modeContext,
            now: now,
            loadedAt: now,
            locale: locale,
            stateProvenanceCopy: stateProvenanceCopy
        )
        state.loadedAt = now
        state.draft = HiveScheduleEditorDraft(
            schedule: schedule,
            minimumHeatingCelsius: entry.minimumHeatingCelsius,
            maximumHeatingCelsius: entry.maximumHeatingCelsius
        )
        state.selectedDay = .monday
        state.editorMode = .viewing
        state.reviewPresentation = nil
        state.replacementConfirmation = nil
        state.saveState = .idle
        refreshDraftDerivedState()
        state.loadState = .loaded
    }

    // MARK: - Edit intents

    func selectDay(_ day: HiveScheduleDay) {
        guard state.editorMode == .editing else { return }
        state.selectedDay = day
    }

    func startEditing() {
        guard !state.readOnly, state.loadState == .loaded, state.draft != nil, !state.isSaving else { return }
        state.editorMode = .editing
        state.reviewPresentation = nil
        state.replacementConfirmation = nil
    }

    func updateStartMinute(day: HiveScheduleDay, slotID: UUID, minute: Int) {
        mutateDraft(.updateStartMinute(day: day, slotID: slotID, minute: min(max(minute, 0), 1_439)))
    }

    func updateHeatingTarget(day: HiveScheduleDay, slotID: UUID, delta: Double) {
        guard let slot = state.draft?.days[day]?.first(where: { $0.id == slotID }),
              case .heating(let current) = slot.value else { return }
        mutateDraft(.updateHeatingTarget(day: day, slotID: slotID, targetCelsius: current + delta))
    }

    func updateHotWaterValue(day: HiveScheduleDay, slotID: UUID, isOn: Bool) {
        mutateDraft(.updateHotWaterValue(day: day, slotID: slotID, isOn: isOn))
    }

    func addSlot(day: HiveScheduleDay) {
        guard let draft = state.draft, HiveScheduleEditingReducer.canAddSlot(to: draft, day: day) else { return }
        mutateDraft(.addSlot(day: day))
    }

    func removeSlot(day: HiveScheduleDay, slotID: UUID) {
        mutateDraft(.removeSlot(day: day, slotID: slotID))
    }

    func copyDay(source: HiveScheduleDay, target: HiveScheduleDay) {
        mutateDraft(.copyDay(source: source, target: target))
    }

    private func mutateDraft(_ event: HiveScheduleEditEvent) {
        guard !state.readOnly,
              state.loadState == .loaded,
              state.editorMode == .editing,
              !state.isSaving,
              let draft = state.draft else { return }
        state.draft = HiveScheduleEditingReducer.reduce(draft, event: event)
        if case .succeeded = state.saveState {
            state.saveState = .idle
        }
        refreshDraftDerivedState()
    }

    private func refreshDraftDerivedState() {
        guard let draft = state.draft else {
            state.draftPresentation = nil
            state.validationIssues = []
            return
        }
        state.draftPresentation = HiveSchedulePresentationFactory.makeDraftPresentation(draft: draft, locale: locale)
        let issues = HiveScheduleEditingReducer.validationIssues(for: draft)
        state.validationIssues = HiveSchedulePresentationFactory.validationIssuePresentations(
            for: issues,
            timeZoneIdentifier: draft.timeZoneIdentifier,
            locale: locale
        )
    }

    // MARK: - Review and explicit destructive confirmation

    /// Moves to whole-week review only when the backend-rule validation is
    /// clean. Invalid drafts stay editable with every validation row visible;
    /// no adapter write or confirmation can start from them.
    @discardableResult
    func reviewReplacement() -> Bool {
        guard !state.readOnly,
              state.editorMode == .editing,
              let draft = state.draft,
              let original = state.originalSchedule,
              let replacement = HiveScheduleEditingReducer.validatedSchedule(for: draft),
              HiveScheduleEditingReducer.isDirty(draft: draft, original: original) else {
            refreshDraftDerivedState()
            return false
        }
        state.reviewPresentation = HiveSchedulePresentationFactory.makeReviewPresentation(
            original: original,
            replacement: replacement,
            locale: locale
        )
        state.editorMode = .reviewing
        state.replacementConfirmation = nil
        return true
    }

    func returnToEditing() {
        guard state.editorMode == .reviewing, !state.isSaving else { return }
        state.editorMode = .editing
        state.reviewPresentation = nil
        state.replacementConfirmation = nil
    }

    /// Creates the exact single-use destructive confirmation model. Calling
    /// this method only stages copy; it never writes to the backend.
    @discardableResult
    func requestReplacementConfirmation() -> HiveScheduleReplacementConfirmation? {
        guard !state.readOnly,
              state.editorMode == .reviewing,
              !state.isSaving,
              let draft = state.draft,
              let original = state.originalSchedule,
              let replacement = HiveScheduleEditingReducer.validatedSchedule(for: draft) else {
            return nil
        }
        let confirmation = HiveSchedulePresentationFactory.makeConfirmation(
            deviceName: state.deviceName,
            original: original,
            replacement: replacement,
            locale: locale
        )
        state.replacementConfirmation = confirmation
        return confirmation
    }

    func cancelReplacementConfirmation(id: UUID) {
        guard state.replacementConfirmation?.id == id else { return }
        state.replacementConfirmation = nil
    }

    /// The only write path. The confirmation ID must match the exact model
    /// returned to the user; stale or repeated IDs are ignored. The backend
    /// still performs its own whole-week validation and verification.
    func confirmReplacement(id: UUID) async {
        guard !state.readOnly,
              state.editorMode == .reviewing,
              !state.isSaving,
              state.replacementConfirmation?.id == id,
              let draft = state.draft,
              let originalSchedule = state.originalSchedule,
              let normalizedOriginal = try? originalSchedule.validated(),
              let replacement = HiveScheduleEditingReducer.validatedSchedule(for: draft) else {
            return
        }

        saveGeneration &+= 1
        let generation = saveGeneration
        state.replacementConfirmation = nil
        state.saveState = .saving
        do {
            // Carry the exact normalized week the edit began from so the
            // backend can reject the write if Hive changed it meanwhile.
            let refreshedDevice = try await backend.replaceSchedule(
                device: device,
                with: replacement,
                original: normalizedOriginal
            )
            guard generation == saveGeneration else { return }
            let refreshedEntry = HiveScheduleEntryPlanner.entry(
                for: refreshedDevice,
                integrationKind: .hive,
                kind: entry.kind
            )
            installLoadedSchedule(
                replacement,
                refreshedDevice: refreshedDevice,
                refreshedEntry: refreshedEntry
            )
            state.saveState = .succeeded(message: "Hive confirmed the whole-week replacement.")
        } catch {
            guard generation == saveGeneration else { return }
            state.saveState = .failed(HiveScheduleErrorCopy.saveFailure(for: error))
            state.editorMode = .reviewing
            // Keep the pre-write review visible: it contains the complete last
            // confirmed week alongside the proposed replacement, so failure
            // never blanks or misrepresents the existing schedule.
            if let original = state.originalSchedule {
                state.reviewPresentation = HiveSchedulePresentationFactory.makeReviewPresentation(
                    original: original,
                    replacement: replacement,
                    locale: locale
                )
            }
        }
    }

    @discardableResult
    func retryAfterSaveFailure() -> HiveScheduleReplacementConfirmation? {
        guard case .failed = state.saveState, state.editorMode == .reviewing else { return nil }
        return requestReplacementConfirmation()
    }

    func discardDraftChanges() {
        guard !state.isSaving,
              let original = state.originalSchedule,
              let draft = state.draft else { return }
        state.draft = HiveScheduleEditingReducer.resetDraft(from: original, draft: draft)
        state.editorMode = .viewing
        state.reviewPresentation = nil
        state.replacementConfirmation = nil
        state.saveState = .idle
        refreshDraftDerivedState()
    }
}
