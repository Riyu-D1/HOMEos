import CoreGraphics
import Foundation

/// Where a pill-slider value commit originated.
///
/// Direct manipulation never emits commits while the finger/pointer is moving:
/// it only updates the local displayed value. A commit is produced once when
/// the direct manipulation ends. Increment and decrement are explicit control
/// actions and therefore commit immediately.
enum PillSliderCommitSource: String, Equatable, Sendable {
    case dragRelease
    case increment
    case decrement
}

struct PillSliderCommit: Equatable, Sendable {
    var value: Double
    var previousValue: Double
    var source: PillSliderCommitSource
}

/// The command-pipeline state relevant to one slider's pending proposal.
enum PillSliderRequestPhase: Equatable, Sendable {
    case idle
    case pending
    case failed
}

/// Direction lock for a drag that begins on the large horizontal pill inside
/// a vertically scrolling detail surface. Vertical movement must remain a
/// scroll gesture rather than being interpreted as a value change merely
/// because the user's finger started on the pill.
enum PillSliderDragAxis: String, Equatable, Sendable {
    case undecided
    case horizontal
    case vertical
}

/// Pure pill-slider stepping, clamping, direct-manipulation and commit
/// semantics. The SwiftUI control is a thin rendering shell over this model so
/// the owner-required "update locally while dragging, commit once on release"
/// behavior is exactly unit-testable.
struct PillSliderModel: Equatable, Sendable {
    var minimumValue: Double
    var maximumValue: Double
    var step: Double
    /// Last locally proposed value. Kept separate from `confirmedValue` so a
    /// failed, rejected, timed-out or cancelled proposal can visibly roll back.
    private(set) var committedValue: Double
    /// Last authoritative value reported by the device.
    private(set) var confirmedValue: Double
    /// Value sent to the device and still awaiting authoritative confirmation.
    private(set) var pendingValue: Double?
    /// Local drag preview, or the pending/confirmed value while not dragging.
    private(set) var displayedValue: Double
    private(set) var isDirectlyManipulating = false
    private var queuedConfirmedValue: Double?

    var isAwaitingConfirmation: Bool { pendingValue != nil }

    init(minimumValue: Double, maximumValue: Double, step: Double, initialValue: Double) {
        precondition(minimumValue.isFinite && maximumValue.isFinite && step.isFinite, "Pill-slider values must be finite")
        precondition(maximumValue > minimumValue, "Pill-slider maximum must exceed minimum")
        precondition(step > 0, "Pill-slider step must be positive")
        self.minimumValue = minimumValue
        self.maximumValue = maximumValue
        self.step = step
        let initial = Self.quantizedClamped(initialValue, minimum: minimumValue, maximum: maximumValue, step: step)
        self.committedValue = initial
        self.confirmedValue = initial
        self.displayedValue = initial
    }

    /// Begins a direct finger/pointer manipulation. The first displayed value
    /// is the last committed value; movement is local-only until release.
    mutating func beginDirectManipulation() {
        guard !isDirectlyManipulating else { return }
        isDirectlyManipulating = true
        displayedValue = committedValue
    }

    /// Updates the local indicator from a normalized drag position. This
    /// deliberately returns nothing and invokes no callback: it must never be
    /// used as a network-command streaming hook.
    mutating func updateDirectManipulation(fraction: Double) {
        if !isDirectlyManipulating {
            beginDirectManipulation()
        }
        let clampedFraction = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        let rawValue = minimumValue + (maximumValue - minimumValue) * clampedFraction
        displayedValue = Self.quantizedClamped(rawValue, minimum: minimumValue, maximum: maximumValue, step: step)
    }

    /// Ends direct manipulation and returns the single release commit when it
    /// changed the value. Dragging away and back to the original value produces
    /// no redundant commit.
    mutating func endDirectManipulation() -> PillSliderCommit? {
        guard isDirectlyManipulating else { return nil }
        isDirectlyManipulating = false
        let commit = commitDisplayedValueIfNeeded(source: .dragRelease)
        if commit == nil, pendingValue == nil, let queuedConfirmedValue {
            confirmedValue = queuedConfirmedValue
            committedValue = queuedConfirmedValue
            displayedValue = queuedConfirmedValue
        } else if let queuedConfirmedValue {
            confirmedValue = queuedConfirmedValue
        }
        queuedConfirmedValue = nil
        return commit
    }

    /// Cancels an interrupted manipulation without committing, restoring the
    /// last confirmed (or still-pending) value as the local display value.
    mutating func cancelDirectManipulation() {
        isDirectlyManipulating = false
        if let queuedConfirmedValue {
            confirmedValue = queuedConfirmedValue
            self.queuedConfirmedValue = nil
        }
        displayedValue = pendingValue ?? confirmedValue
    }

    /// Accessibility increment and keyboard/pointer endpoint-button increment.
    /// This is an explicit action, so it commits once immediately.
    mutating func increment() -> PillSliderCommit? {
        setAndCommit(committedValue + step, source: .increment)
    }

    /// Accessibility decrement and keyboard/pointer endpoint-button decrement.
    /// This is an explicit action, so it commits once immediately.
    mutating func decrement() -> PillSliderCommit? {
        setAndCommit(committedValue - step, source: .decrement)
    }

    /// Synchronizes externally confirmed state into the control. Authoritative
    /// updates received during a drag are queued and applied when that touch
    /// ends rather than moving the indicator under the finger.
    mutating func synchronizeExternalValue(_ value: Double) {
        let synchronized = Self.quantizedClamped(value, minimum: minimumValue, maximum: maximumValue, step: step)
        if isDirectlyManipulating {
            confirmedValue = synchronized
            queuedConfirmedValue = synchronized
            return
        }
        queuedConfirmedValue = nil
        confirmedValue = synchronized
        // Any authoritative update resolves an outstanding proposal, whether it
        // confirms the proposed value or contradicts it.
        pendingValue = nil
        committedValue = synchronized
        displayedValue = synchronized
    }

    /// Resolves a proposal after the command pipeline finishes. The only
    /// authoritative value is the device's confirmed value; an unconfirmed
    /// proposal is replaced by it so rejected/timed-out changes roll back.
    mutating func reconcileAfterRequest(confirmedValue value: Double) {
        let synchronized = Self.quantizedClamped(value, minimum: minimumValue, maximum: maximumValue, step: step)
        confirmedValue = synchronized
        queuedConfirmedValue = nil
        pendingValue = nil
        guard !isDirectlyManipulating else { return }
        committedValue = synchronized
        displayedValue = synchronized
    }

    /// Used by local-only drafts (for example the boost target picker, which
    /// does not submit a command until a later review action).
    mutating func acceptPendingLocally() {
        guard let pendingValue else { return }
        confirmedValue = pendingValue
        committedValue = pendingValue
        displayedValue = pendingValue
        self.pendingValue = nil
    }

    /// The normalized displayed position, useful for rendering the fill.
    var displayedFraction: Double {
        Self.fraction(forValue: displayedValue, minimum: minimumValue, maximum: maximumValue)
    }

    static func fraction(forValue value: Double, minimum: Double, maximum: Double) -> Double {
        guard maximum > minimum else { return 0 }
        return min(max((value - minimum) / (maximum - minimum), 0), 1)
    }

    /// Resolves the initial direction of a pill drag without consuming a
    /// vertical detail-scroll gesture. A small dead zone avoids classifying
    /// ordinary touch jitter; once the dead zone is crossed, horizontal motion
    /// must be clearly dominant before the pill starts moving its value. Ties
    /// and mostly vertical diagonals deliberately favour scrolling: a missed
    /// first horizontal point is recoverable, while an accidental thermostat
    /// or brightness proposal caused by trying to scroll is not.
    static func dragAxis(
        translation: CGSize,
        decisionDistance: CGFloat = 8,
        horizontalDominanceRatio: CGFloat = 1.25
    ) -> PillSliderDragAxis {
        let horizontal = abs(translation.width)
        let vertical = abs(translation.height)
        guard horizontal.isFinite,
              vertical.isFinite,
              decisionDistance.isFinite,
              horizontalDominanceRatio.isFinite else {
            return .undecided
        }
        guard max(horizontal, vertical) >= decisionDistance else { return .undecided }
        return horizontal > vertical * horizontalDominanceRatio ? .horizontal : .vertical
    }

    /// Converts a drag x-position inside the pill track into a normalized
    /// fraction using the owner-mandated horizontal inset. Right-to-left input
    /// is mirrored so lower values remain at the logical leading endpoint.
    static func dragFraction(
        locationX: CGFloat,
        width: CGFloat,
        horizontalInset: CGFloat,
        isRightToLeft: Bool = false
    ) -> Double {
        let usableWidth = width - horizontalInset * 2
        guard usableWidth > 0 else { return 0 }
        let raw = Double((locationX - horizontalInset) / usableWidth)
        let clamped = min(max(raw.isFinite ? raw : 0, 0), 1)
        return isRightToLeft ? 1 - clamped : clamped
    }

    /// Quantizes to the nearest step after clamping to the inclusive range.
    static func quantizedClamped(_ value: Double, minimum: Double, maximum: Double, step: Double) -> Double {
        precondition(step > 0, "Pill-slider step must be positive")
        let clamped = min(max(value, minimum), maximum)
        let steps = ((clamped - minimum) / step).rounded()
        let quantized = minimum + steps * step
        let result = min(max(quantized, minimum), maximum)
        // Avoid presenting floating-point residue such as 20.499999999999996
        // for values that are exactly representable at the configured step.
        let nearestInteger = result.rounded()
        if abs(result - nearestInteger) < 0.000_000_001 {
            return nearestInteger
        }
        return result
    }

    private mutating func commitDisplayedValueIfNeeded(source: PillSliderCommitSource) -> PillSliderCommit? {
        guard displayedValue != committedValue else { return nil }
        let previous = committedValue
        committedValue = displayedValue
        pendingValue = committedValue
        return PillSliderCommit(value: committedValue, previousValue: previous, source: source)
    }

    private mutating func setAndCommit(_ value: Double, source: PillSliderCommitSource) -> PillSliderCommit? {
        let newValue = Self.quantizedClamped(value, minimum: minimumValue, maximum: maximumValue, step: step)
        guard newValue != committedValue else {
            displayedValue = committedValue
            return nil
        }
        let previous = committedValue
        committedValue = newValue
        pendingValue = newValue
        displayedValue = newValue
        isDirectlyManipulating = false
        queuedConfirmedValue = nil
        return PillSliderCommit(value: newValue, previousValue: previous, source: source)
    }
}
