import UIKit
import Combine
import Foundation

/// Idle-state machine behind the owner-brief "always-on dedicated appliance"
/// behaviour (docs/brief/product-brief.txt section 8).
///
/// The iPad mini 4 cannot wake a genuinely sleeping display from a screen
/// tap, so the panel must never truly sleep while it is on duty: the app
/// disables the system idle timer separately, and this monitor decides when
/// the *in-app* dark ambient display takes over. Any interaction returns to
/// the full dashboard immediately.
///
/// The machine is deliberately UI-free and clock-injected so the transition
/// logic is verifiable in unit tests without rendering or real time.
/// Idle-timeout defaults, deliberately outside the MainActor-isolated
/// monitor so they can be referenced from any isolation context.
enum KioskIdleDefaults {
    /// Seconds of no observed interaction before the ambient display engages.
    /// Two minutes matches wall-panel expectations: long enough that reading
    /// the dashboard never triggers it, short enough that an unattended panel
    /// spends most of its life dark.
    static let timeout: TimeInterval = 120
}

@MainActor
final class KioskIdleMonitor: ObservableObject {

    enum State: Equatable {
        /// Full interactive dashboard.
        case active
        /// Dark low-distraction ambient display; first interaction restores.
        case ambient
    }

    @Published private(set) var state: State = .active

    private let idleTimeout: TimeInterval
    private let now: () -> Date
    private var lastInteraction: Date
    private var timer: Timer?

    /// Production factory honouring the `--kiosk-idle-timeout <seconds>`
    /// launch argument. The argument exists for UI tests, which cannot
    /// honestly wait out the two-minute production timeout; it is not a
    /// user-facing setting.
    static func productionDefault() -> KioskIdleMonitor {
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--kiosk-idle-timeout"),
           arguments.indices.contains(index + 1),
           let override = TimeInterval(arguments[index + 1]),
           override > 0 {
            return KioskIdleMonitor(idleTimeout: override)
        }
        return KioskIdleMonitor()
    }

    init(
        idleTimeout: TimeInterval = KioskIdleDefaults.timeout,
        now: @escaping () -> Date = Date.init,
        startsImmediately: Bool = true
    ) {
        self.idleTimeout = idleTimeout
        self.now = now
        self.lastInteraction = now()
        if startsImmediately {
            start()
        }
    }

    deinit {
        timer?.invalidate()
    }

    /// Begins periodic idle evaluation. Safe to call more than once.
    func start() {
        guard timer == nil else { return }
        // One second granularity is far finer than the two-minute timeout and
        // keeps the ambient engagement prompt without meaningfully costing
        // power on a mains-powered panel.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.evaluateIdleState()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Records any user interaction with the panel. Interaction always
    /// restores the full dashboard, including the interaction that first
    /// dismisses the ambient display.
    func userInteracted() {
        lastInteraction = now()
        if state != .active {
            state = .active
        }
    }

    /// Evaluates whether the idle timeout has elapsed. Exposed (rather than
    /// hidden behind the timer) so tests can drive the machine deterministically;
    /// the production timer simply calls this once per second.
    func evaluateIdleState() {
        guard state == .active else { return }
        if now().timeIntervalSince(lastInteraction) >= idleTimeout {
            state = .ambient
        }
    }
}

/// Lowers the screen brightness while the ambient display is up and puts the
/// owner's level back on wake or when HOMEos leaves the foreground. Uses only
/// the public `UIScreen.brightness`; the backlight never turns fully off, so
/// a tap always wakes straight into HOMEos.
@MainActor
enum AmbientBrightness {
    static let dimmedLevel: CGFloat = 0.05
    private static var savedLevel: CGFloat?

    static func dim() {
        guard savedLevel == nil else { return }
        savedLevel = UIScreen.main.brightness
        UIScreen.main.brightness = min(UIScreen.main.brightness, dimmedLevel)
    }

    static func restore() {
        guard let level = savedLevel else { return }
        savedLevel = nil
        UIScreen.main.brightness = level
    }
}
