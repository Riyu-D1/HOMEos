import SwiftUI

/// The dark, low-distraction ambient display required by the owner brief
/// (product-brief.txt section 8): while the panel is unattended it shows
/// almost nothing — a large clock and the date — and any touch returns
/// immediately to the full dashboard.
///
/// The overlay consumes the waking touch deliberately: the first interaction
/// is a wake signal, not a command, so it must not fall through to whatever
/// control happens to sit underneath. Subsequent interactions reach the
/// dashboard normally because the overlay is gone by then.
struct AmbientOverlayView: View {
    var onWake: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.92)
            VStack(spacing: Theme.Spacing.baseGrid) {
                // One minute granularity: an always-on ambient panel must not
                // wake the render loop every second just to refresh a clock
                // that shows hours and minutes.
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(spacing: Theme.Spacing.baseGrid) {
                        Text(context.date, style: .time)
                            .font(.system(size: 96, weight: .thin, design: .rounded))
                            .monospacedDigit()
                        Text(context.date, style: .date)
                            .font(.title3)
                    }
                }
            }
            .foregroundColor(Color.white.opacity(0.55))
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        // minimumDistance: 0 makes the drag gesture fire on touch-down, so
        // the wake responds to any contact — tap, swipe or the start of a
        // scroll — rather than only to completed taps.
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in onWake() }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Ambient display"))
        .accessibilityHint(Text("Touch to return to the dashboard"))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("kiosk.ambient")
    }
}
