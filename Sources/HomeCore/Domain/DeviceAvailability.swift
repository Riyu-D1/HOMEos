import Foundation

/// One canonical availability decision for a device. Tiles, detail sheets,
/// automation resolution and command submission all use this policy so an
/// integration-health problem cannot be treated as online in one surface and
/// offline in another.
public enum DeviceAvailability: String, Equatable, Sendable {
    case unsupported
    case offline
    case stale
    case unknown
    case current

    public var canControl: Bool { self == .current }

    public static func resolve(device: Device, adapterHealth: AdapterHealth?) -> DeviceAvailability {
        if adapterHealth?.state == .unsupported {
            return .unsupported
        }
        if let adapterHealth {
            switch adapterHealth.state {
            case .notConfigured, .needsAuthentication, .offline:
                return .offline
            case .unsupported, .authenticating, .ready, .degraded:
                break
            }
        }
        if device.connectivity == .offline || !device.state.isReachable {
            return .offline
        }
        if device.state.isStale {
            return .stale
        }
        if device.connectivity == .unknown {
            return .unknown
        }
        return .current
    }
}

/// Vendor payloads occasionally report equal, reversed or non-finite bounds.
/// Mapping and UI must reject those ranges rather than trapping in a slider
/// initializer.
public enum DeviceCapabilityBounds {
    public static func isValidIncreasing(_ minimum: Double, _ maximum: Double) -> Bool {
        minimum.isFinite && maximum.isFinite && maximum > minimum
    }

    public static func isValidIncreasing(_ minimum: Int, _ maximum: Int) -> Bool {
        maximum > minimum
    }

    public static func isValidInclusiveRange(_ minimum: Double, _ maximum: Double, step: Double) -> Bool {
        isValidIncreasing(minimum, maximum) && step.isFinite && step > 0
    }
}
