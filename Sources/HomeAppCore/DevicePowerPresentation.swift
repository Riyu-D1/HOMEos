import Foundation
import HomeCore

/// View-independent power/status presentation for a device tile.
///
/// The important honesty rule is that `lastKnownPower` is never enough to make a
/// device visually active. A current on state requires a fresh, reachable, non-stale
/// authoritative snapshot. Offline, stale and unknown states remain neutral even when
/// their last-known power value was `true`.
public struct DevicePowerPresentation: Hashable, Sendable {
    public enum Status: String, Codable, Sendable {
        case unsupported
        case offline
        case stale
        case unknown
        case pending
        case off
        case on
    }

    /// Semantic emphasis only; exact colors/materials belong to the view layer.
    /// Pending emphases describe the requested end state and must be rendered as
    /// unconfirmed, not as confirmed success.
    public enum VisualEmphasis: String, Codable, Sendable {
        case neutral
        case active
        case pendingOn
        case pendingOff
        case pendingNeutral
    }

    public let status: Status
    public let lastKnownPower: Bool?
    public let confirmedPower: Bool?
    public let requestedPower: Bool?
    public let visualEmphasis: VisualEmphasis

    public init(status: Status, lastKnownPower: Bool?, confirmedPower: Bool?, requestedPower: Bool?) {
        self.status = status
        self.lastKnownPower = lastKnownPower
        self.confirmedPower = confirmedPower
        self.requestedPower = requestedPower
        switch (status, requestedPower) {
        case (.on, _):
            visualEmphasis = .active
        case (.pending, .some(true)):
            visualEmphasis = .pendingOn
        case (.pending, .some(false)):
            visualEmphasis = .pendingOff
        case (.pending, .none):
            visualEmphasis = .pendingNeutral
        default:
            visualEmphasis = .neutral
        }
    }

    /// True only when the authoritative current state is confirmed on. It is
    /// deliberately false for pending-on, stale-on, offline-on and unknown states.
    public var isConfirmedCurrentlyOn: Bool {
        status == .on
    }
}

public enum DevicePowerPresenter {
    /// - Parameters:
    ///   - adapterHealth: Optional health for the device's owning integration. Offline,
    ///     unconfigured and authentication-blocked integrations force a neutral offline
    ///     presentation even when a cached device value was last known on; exact
    ///     authentication copy remains available from the published health snapshot.
    public static func presentation(
        for device: Device,
        pendingCommand: PendingCommand? = nil,
        adapterHealth: AdapterHealth? = nil
    ) -> DevicePowerPresentation {
        let lastKnownPower = device.state[.power]?.boolValue
        let requestedPower = pendingCommand?.requestedPowerState

        guard let powerCapability = device.capability(.power) else {
            return DevicePowerPresentation(
                status: .unsupported,
                lastKnownPower: lastKnownPower,
                confirmedPower: nil,
                requestedPower: requestedPower
            )
        }
        if case .power(let power) = powerCapability, !power.isWritable {
            return DevicePowerPresentation(
                status: .unsupported,
                lastKnownPower: lastKnownPower,
                confirmedPower: nil,
                requestedPower: requestedPower
            )
        }

        if let adapterHealth {
            switch adapterHealth.state {
            case .unsupported:
                return DevicePowerPresentation(
                    status: .unsupported,
                    lastKnownPower: lastKnownPower,
                    confirmedPower: nil,
                    requestedPower: requestedPower
                )
            case .notConfigured, .needsAuthentication, .offline:
                return DevicePowerPresentation(
                    status: .offline,
                    lastKnownPower: lastKnownPower,
                    confirmedPower: nil,
                    requestedPower: requestedPower
                )
            case .authenticating, .ready, .degraded:
                break
            }
        }

        if device.connectivity == .offline || !device.state.isReachable {
            return DevicePowerPresentation(
                status: .offline,
                lastKnownPower: lastKnownPower,
                confirmedPower: nil,
                requestedPower: requestedPower
            )
        }

        if device.state.isStale {
            return DevicePowerPresentation(
                status: .stale,
                lastKnownPower: lastKnownPower,
                confirmedPower: nil,
                requestedPower: requestedPower
            )
        }

        guard device.connectivity != .unknown, let power = lastKnownPower else {
            return DevicePowerPresentation(
                status: .unknown,
                lastKnownPower: lastKnownPower,
                confirmedPower: nil,
                requestedPower: requestedPower
            )
        }

        if pendingCommand != nil {
            return DevicePowerPresentation(
                status: .pending,
                lastKnownPower: lastKnownPower,
                confirmedPower: power,
                requestedPower: requestedPower
            )
        }

        return DevicePowerPresentation(
            status: power ? .on : .off,
            lastKnownPower: lastKnownPower,
            confirmedPower: power,
            requestedPower: nil
        )
    }
}
