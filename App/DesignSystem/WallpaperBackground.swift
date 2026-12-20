import SwiftUI

/// Full-bleed background using the owner's chosen built-in wallpaper. Each
/// instance observes the stored choice, so a change in Settings repaints
/// every screen without resetting navigation.
struct WallpaperBackground: View {
    @AppStorage(Theme.Wallpaper.Option.defaultsKey) private var selection = Theme.Wallpaper.Option.daylight.rawValue

    var body: some View {
        (Theme.Wallpaper.Option(rawValue: selection) ?? .daylight)
            .artwork
            .ignoresSafeArea()
    }
}

extension Theme.Wallpaper.Option {
    /// Two static vector contours share the palette used by contrast tests.
    /// Drawing in unit coordinates keeps the picker and both rotations alike.
    var artwork: some View {
        linearGradient.overlay {
            if self != .graphite {
                Horizon()
                    .fill(stops[0].color.color.opacity(0.55))
                Horizon()
                    .fill(stops[2].color.color.opacity(0.8))
                    .scaleEffect(x: -1, y: 0.72, anchor: .bottom)
            }
        }
    }
}

private struct Horizon: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0.32))
        path.addCurve(to: CGPoint(x: 1, y: 0.55),
                      control1: CGPoint(x: 0.37, y: 0.34),
                      control2: CGPoint(x: 0.4, y: 1.06))
        path.addLine(to: CGPoint(x: 1, y: 1))
        path.addLine(to: CGPoint(x: 0, y: 1))
        path.closeSubpath()
        return path.applying(CGAffineTransform(scaleX: rect.width, y: rect.height))
    }
}
