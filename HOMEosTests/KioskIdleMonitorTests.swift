import Foundation
import Testing
@testable import HOMEos

/// Verifies the kiosk idle machine behind the owner-brief always-on panel
/// behaviour: ambient engages only after the full timeout with no interaction,
/// interaction inside the window prevents it, and any interaction — including
/// the ambient-dismissing touch itself — restores the full dashboard.
@MainActor
struct KioskIdleMonitorTests {

    private final class Clock {
        var current = Date(timeIntervalSince1970: 1_000_000)
        func advance(_ seconds: TimeInterval) {
            current = current.addingTimeInterval(seconds)
        }
    }

    private func makeMonitor(
        timeout: TimeInterval = 120,
        clock: Clock
    ) -> KioskIdleMonitor {
        KioskIdleMonitor(idleTimeout: timeout, now: { clock.current }, startsImmediately: false)
    }

    @Test func staysActiveInsideTheIdleWindow() {
        let clock = Clock()
        let monitor = makeMonitor(clock: clock)
        clock.advance(119)
        monitor.evaluateIdleState()
        #expect(monitor.state == .active)
    }

    @Test func engagesAmbientAtTheTimeout() {
        let clock = Clock()
        let monitor = makeMonitor(clock: clock)
        clock.advance(120)
        monitor.evaluateIdleState()
        #expect(monitor.state == .ambient)
    }

    @Test func interactionInsideTheWindowPreventsAmbient() {
        let clock = Clock()
        let monitor = makeMonitor(clock: clock)
        clock.advance(110)
        monitor.userInteracted()
        clock.advance(110)
        monitor.evaluateIdleState()
        #expect(monitor.state == .active)
        clock.advance(10)
        monitor.evaluateIdleState()
        #expect(monitor.state == .ambient)
    }

    @Test func interactionRestoresFromAmbient() {
        let clock = Clock()
        let monitor = makeMonitor(clock: clock)
        clock.advance(200)
        monitor.evaluateIdleState()
        #expect(monitor.state == .ambient)
        monitor.userInteracted()
        #expect(monitor.state == .active)
    }

    @Test func ambientDoesNotReEngageWithoutAFullFreshWindow() {
        let clock = Clock()
        let monitor = makeMonitor(clock: clock)
        clock.advance(200)
        monitor.evaluateIdleState()
        monitor.userInteracted()
        // Waking at t=200 starts a fresh window: 119 more seconds must not
        // re-engage even though 319 seconds have passed since the very first
        // interaction baseline.
        clock.advance(119)
        monitor.evaluateIdleState()
        #expect(monitor.state == .active)
    }
}
