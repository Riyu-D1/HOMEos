import SwiftUI

/// Full-bleed background using the owner's chosen built-in wallpaper. Each
/// instance observes the stored choice, so a change in Settings repaints
/// every screen without resetting navigation.
struct WallpaperBackground: View {
    @AppStorage(Theme.Wallpaper.Option.defaultsKey) private var selection = Theme.Wallpaper.Option.daylight.rawValue

    var body: some View {
        (Theme.Wallpaper.Option(rawValue: selection) ?? .daylight)
            .linearGradient
            .ignoresSafeArea()
    }
}
