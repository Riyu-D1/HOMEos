import Foundation
import os

/// Secret-free Ring diagnostics in the unified log (subsystem
/// `com.riyud1.homeos`, category `ring`). Only protocol facts are logged:
/// status codes, timings, message method names, state names and the
/// non-identifying device fields that drive status mapping. Never tokens,
/// tickets, SDP bodies, ICE candidates, names, IDs or addresses.
public enum RingDiagnostics {
    public static let log = Logger(subsystem: "com.riyud1.homeos", category: "ring")

    /// Error summary that is safe to log. Foundation errors can embed the
    /// failing URL in their description, and the signalling URL carries the
    /// Ring ticket, so only the type, domain and code are ever logged.
    public static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        return "\(type(of: error)) domain=\(nsError.domain) code=\(nsError.code)"
    }

    /// Allowlist for authentication diagnostics. Only the challenge delivery
    /// state name is ever logged — never phone numbers, emails, usernames,
    /// codes or raw response bodies.
    private static let allowedAuthStates: Set<String> = ["totp", "sms", "email"]

    static func logAuthChallenge(state: String?) {
        guard let state else {
            log.info("auth challenge state=unknown")
            return
        }
        let safeState = allowedAuthStates.contains(state) ? state : "other"
        log.info("auth challenge state=\(safeState, privacy: .public)")
    }

    /// One line per camera describing the fields HOMEos maps status from.
    static func logInventory(_ response: JSONValue) {
        for group in ["doorbots", "authorized_doorbots", "stickup_cams"] {
            for (index, camera) in (response[group]?.arrayValue ?? []).enumerated() {
                let alerts = camera["alerts"]
                let line = [
                    "group=\(group)#\(index)",
                    "kind=\(camera["kind"]?.stringValue ?? "nil")",
                    "alerts.connection=\(alerts?["connection"]?.stringValue ?? "nil")",
                    "alerts.battery=\(alerts?["battery"]?.stringValue ?? "nil")",
                    "power_mode=\(camera["settings"]?["power_mode"]?.stringValue ?? "nil")",
                    "motion_detection_enabled=\(camera["settings"]?["motion_detection_enabled"].map { "\($0)" } ?? "nil")",
                    "battery_life=\(camera["battery_life"] == nil ? "absent" : "present")",
                    "external_connection=\(camera["external_connection"].map { "\($0)" } ?? "nil")",
                    "health.battery_percentage=\(camera["health"]?["battery_percentage"] == nil ? "absent" : "present")"
                ].joined(separator: " ")
                log.info("inventory \(line, privacy: .public)")
            }
        }
    }
}
