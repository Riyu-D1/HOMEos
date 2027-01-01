import Foundation
import HomeAppCore
import HomeCore

/// Pure value row for Ring cloud-history presentation. Sorting/filtering and
/// recording classification are centralized here rather than duplicated in the
/// row control bodies; the bounded history contains at most eight rows.
struct RingEventHistoryRowPresentation: Identifiable, Equatable {
    var id: String
    var eventID: String
    var kind: String
    var title: String
    var occurredAt: Date?
    var occurrenceCopy: String
    var recordingAvailability: RingRecordingAvailability
    var recordingCopy: String

    var canPreparePlayback: Bool {
        recordingAvailability == .ready
    }
}

enum RingMediaPresentation {
    static let liveViewUnavailableCopy = "Live view isn’t available for this camera."
    static let snapshotStillImageCopy = "A snapshot is a still image fetched from Ring. It is not live view."
    static let cloudHistoryDelayCopy = "Ring history can be delayed. It isn’t realtime."
    static let recordingUncertaintyCopy = "Recording availability can depend on connection, subscription and encryption. A reported recording can still fail if the clip expired or access is revoked."

    static func historyRows(events: [RingEventRecord], device: Device, now: Date) -> [RingEventHistoryRowPresentation] {
        events
            .filter { normalizedEventKind($0.kind) == "motion" || normalizedEventKind($0.kind) == "ding" }
            .sorted { lhs, rhs in
                let lhsDate = lhs.occurredAt ?? .distantPast
                let rhsDate = rhs.occurredAt ?? .distantPast
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return lhs.id > rhs.id
            }
            .map { event in
                let kind = normalizedEventKind(event.kind)
                let availability = RingMediaEligibility.recordingAvailability(device: device, event: event)
                return RingEventHistoryRowPresentation(
                    id: event.id,
                    eventID: event.id,
                    kind: kind,
                    title: kind == "ding" ? "Doorbell" : "Motion",
                    occurredAt: event.occurredAt,
                    occurrenceCopy: occurrenceCopy(kind: kind, occurredAt: event.occurredAt, now: now),
                    recordingAvailability: availability,
                    recordingCopy: recordingAvailabilityCopy(availability, device: device)
                )
            }
    }

    static func occurrenceCopy(kind: String, occurredAt: Date?, now: Date) -> String {
        guard let occurredAt else {
            return "Time not reported by Ring"
        }
        let age = DeviceDetailPresentation.coarseAge(from: occurredAt, to: now)
        let ageText = age == "just now" ? "just now" : "about \(age)"
        return kind == "ding" ? "Pressed \(ageText)" : "Detected \(ageText)"
    }

    static func recordingAvailabilityCopy(_ availability: RingRecordingAvailability, device: Device? = nil) -> String {
        switch availability {
        case .unsupported:
            if device?.metadata["ring.recordingSubscriptionInactive"] == "true" {
                return "Recording isn’t available for this camera. Ring reports no active recording subscription."
            }
            return "Recording isn’t available for this camera."
        case .ready:
            return "Ring reports a recording"
        case .processing:
            return "Recording is still processing"
        case .unavailable:
            return "Recording isn’t available"
        case .unknown:
            return "Recording status is unknown"
        }
    }

    static func historySubjectCopy(device: Device) -> String {
        let motion = device.supports(.motionEvents)
        let ding = device.supports(.dingEvents)
        if motion && ding { return "motion and doorbell events" }
        if ding { return "doorbell events" }
        return "motion events"
    }

    /// Short age label so a cached still never reads as live. Updates when the
    /// staggered media scheduler publishes a tick, not every second.
    static func snapshotAgeCopy(age: TimeInterval?) -> String {
        guard let age, age >= 0 else { return "age unknown" }
        if age < 10 { return "just now" }
        if age < 60 { return "\(Int(age)) sec ago" }
        let minutes = Int(age / 60)
        return minutes == 1 ? "1 min ago" : "\(minutes) min ago"
    }

    static func snapshotFailureCopy(_ failure: RingMediaFailure) -> String {
        mediaFailureCopy(failure, mediaNoun: "snapshot")
    }

    static func historyFailureCopy(_ failure: RingMediaFailure) -> String {
        mediaFailureCopy(failure, mediaNoun: "history")
    }

    static func recordingFailureCopy(_ failure: RingMediaFailure) -> String {
        mediaFailureCopy(failure, mediaNoun: "recording")
    }

    /// Compact tile copy. Detail surfaces use the fuller `mediaFailureCopy`.
    static func tileFailureCopy(_ failure: RingMediaFailure) -> String {
        switch failure {
        case .authenticationRequired:
            return "Ring sign-in needed"
        case .deviceUnavailable:
            return "Camera unavailable"
        case .accessRestricted:
            return "Snapshot restricted"
        case .rateLimited:
            return "Ring rate limited"
        case .connectionUnavailable:
            return "Snapshot unavailable"
        case .unsupported:
            return "Snapshot unsupported"
        case .invalidMedia:
            return "Snapshot unreadable"
        case .recordingUnavailable, .unknown, .cancelled, .requestAlreadyInProgress, .notConfigured:
            return "Snapshot unavailable"
        }
    }

    static func tileAccessibilityValue(base: String, state: RingSnapshotMediaState) -> String {
        var parts = [base]
        if let image = state.image {
            let timeText = DateFormatter.localizedString(from: image.fetchedAt, dateStyle: .none, timeStyle: .short)
            parts.append("Still snapshot fetched by HOMEos at \(timeText); capture time not reported. A snapshot is not live view.")
        }
        if state.isLoading {
            parts.append(state.image == nil ? "Checking snapshot." : "Refreshing snapshot.")
        }
        if let failure = state.failure, !state.isLoading {
            parts.append(tileFailureCopy(failure) + ".")
            if state.image != nil {
                parts.append("Showing an earlier snapshot that may be stale.")
            }
        }
        return parts.joined(separator: " ")
    }

    static func playbackFailureCopy() -> String {
        "The recording couldn’t be played. It may have expired, be encrypted, or the connection may have dropped."
    }

    private static func mediaFailureCopy(_ failure: RingMediaFailure, mediaNoun: String) -> String {
        switch failure {
        case .cancelled:
            return "The \(mediaNoun) request was cancelled."
        case .requestAlreadyInProgress:
            return "The \(mediaNoun) request is already in progress."
        case .notConfigured:
            return "Ring isn’t configured, so \(mediaNoun) can’t be checked."
        case .authenticationRequired:
            return "Ring sign-in needs attention before \(mediaNoun) can be checked."
        case .deviceUnavailable:
            return "The camera is unavailable, so \(mediaNoun) can’t be checked."
        case .unsupported:
            return "Ring \(mediaNoun) isn’t supported for this camera."
        case .accessRestricted:
            return "Ring didn’t allow access to this \(mediaNoun). Subscription or encryption settings may prevent access."
        case .rateLimited(let retryAfterSeconds):
            if let retryAfterSeconds, retryAfterSeconds > 0 {
                return "Ring is rate limiting requests. Try again in about \(retryAfterSeconds) seconds."
            }
            return "Ring is rate limiting requests. Try again later."
        case .connectionUnavailable:
            return "HOMEos couldn’t reach Ring. Check the connection and try again."
        case .invalidMedia:
            if mediaNoun == "snapshot" {
                return "Ring returned a snapshot HOMEos couldn’t read."
            }
            if mediaNoun == "recording" {
                return "Ring returned a recording response HOMEos couldn’t use."
            }
            return "Ring returned \(mediaNoun) data HOMEos couldn’t read."
        case .recordingUnavailable:
            if mediaNoun == "recording" {
                return "This recording isn’t available. It may have expired or Ring may not have finished it."
            }
            return "This \(mediaNoun) isn’t available."
        case .unknown:
            return "Ring \(mediaNoun) couldn’t be checked. Try again."
        }
    }

    private static func normalizedEventKind(_ kind: String) -> String {
        kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
