import SwiftUI

/// Owner-mandated color tokens from `docs/design/design-system.md` section 5.
///
/// The hex values are sRGB reference values serialized as explicit light/dark
/// token pairs. They are the single source of truth for product surfaces:
/// views must resolve these tokens rather than hard-coding design literals.
extension Theme {

    // MARK: - Wallpaper, core surfaces and text

    enum Colors {
        /// Cool upper wash of the static wallpaper gradient.
        static let wallpaperTop = DynamicColorValue(lightHex: "#DCE9F5", darkHex: "#091724")
        /// Neutral middle transition of the static wallpaper gradient.
        static let wallpaperMiddle = DynamicColorValue(lightHex: "#F4EFE7", darkHex: "#111925")
        /// Warm lower glow of the static wallpaper gradient.
        static let wallpaperBottom = DynamicColorValue(lightHex: "#EADFD2", darkHex: "#231B17")

        /// Sheets, detail panels and the opaque material-fallback surface.
        static let surface = DynamicColorValue(lightHex: "#FFFEFA", darkHex: "#1B1C1F")
        /// Sparse separators and the material-fallback edge.
        static let separator = DynamicColorValue(lightHex: "#CFCBC2", darkHex: "#3B3C41")
        /// Essential primary text on solid/material surfaces. Measures
        /// 16.68:1 (light) and 15.07:1 (dark) against `surface` — far above
        /// the 7:1 enhanced-legibility target — so the increased-contrast
        /// variants deliberately serialize the same values.
        static let textPrimary = DynamicColorValue(lightHex: "#1D1D1F", darkHex: "#F2F1EC")
        /// Essential secondary text/status. The light value measures 5.57:1
        /// on `tileOffFallback` — above the 4.5:1 minimum but short of the
        /// 7:1 enhanced-legibility target — so its light increased-contrast
        /// variant is deliberately strengthened: the documented hue darkened
        /// to 80% intensity (#4A4844), measuring 7.39:1 on `tileOffFallback`.
        /// The dark value already measures 7.60:1 and deliberately serializes
        /// unchanged. Normal values are never altered.
        static let textSecondary = DynamicColorValue(
            light: .verified(hex: "#5C5A55"),
            dark: .verified(hex: "#B8B7AF"),
            lightIncreasedContrast: .verified(hex: "#4A4844"),
            darkIncreasedContrast: .verified(hex: "#B8B7AF")
        )

        // MARK: Tile fill and text

        /// Confirmed-current active/on tile fill over wallpaper. Translucent by
        /// design; Reduce Transparency or Increase Contrast resolve it to
        /// opaque white instead (see `TileFillPolicy`).
        static let tileOnFill = DynamicColorValue(
            light: .white.withAlpha(0.92),
            dark: .white.withAlpha(0.88)
        )
        /// Pressed active tile fill.
        static let tileOnPressed = DynamicColorValue(
            light: .white.withAlpha(0.78),
            dark: .white.withAlpha(0.72)
        )
        /// Opaque pressed active-tile fill for Reduce Transparency / Increase
        /// Contrast, where the unpressed active fill resolves to plain opaque
        /// white and therefore needs a visibly distinct solid pressed partner.
        ///
        /// Derivation: the pressed fill's exact white contribution composited
        /// over a black reference — the lower bound of the real
        /// pressed-over-wallpaper treatment, since every actual wallpaper stop
        /// can only brighten it. Each serialized luminance matches its pressed
        /// alpha (0.78/0.72) within hex rounding, and the dark value also
        /// matches the measured composite over the darkest dark wallpaper stop
        /// exactly. Both stay clearly dimmed from opaque white (10–13% channel
        /// reduction, visible without motion) while keeping better than 12:1
        /// contrast for the active-tile text tokens.
        static let tileOnPressedOpaqueFallback = DynamicColorValue(
            lightHex: "#E5E5E5", darkHex: "#DDDDDD"
        )
        /// Device name/primary text on the bright active tile in both appearances.
        static let tileOnTextPrimary = DynamicColorValue(uniformHex: "#1C1C1E")
        /// State/value text on the bright active tile in both appearances.
        static let tileOnTextSecondary = DynamicColorValue(uniformHex: "#4A4740")
        /// Subtle decorative boundary for the bright tile; never the sole state cue.
        static let tileOnBorder = DynamicColorValue(
            light: .black.withAlpha(0.08),
            dark: .black.withAlpha(0.10)
        )
        /// Opaque Reduce Transparency / Increase Contrast replacement for the
        /// off tile's `thinMaterial`.
        static let tileOffFallback = DynamicColorValue(lightHex: "#E9E7E1", darkHex: "#242529")
        /// Pressed off fallback when transparency is reduced.
        static let tileOffPressedFallback = DynamicColorValue(lightHex: "#DFDCD6", darkHex: "#2B2C31")
        /// Decorative hairline boundary for off tiles at its documented
        /// reduced emphasis. Increase Contrast uses the same hues at full
        /// strength (alpha 1); see `tileOffBorderFullStrength`.
        static let tileOffBorder = DynamicColorValue(
            lightHex: "#87837B", darkHex: "#736E64",
            lightAlpha: 0.35, darkAlpha: 0.45
        )
        /// Full-strength variant of the off-tile border hues, required at 1 pt
        /// under Increase Contrast.
        static let tileOffBorderFullStrength = DynamicColorValue(lightHex: "#87837B", darkHex: "#736E64")
    }

    // MARK: - Wallpaper gradient

    /// The static wallpaper-style gradient. It never animates: no motion, no
    /// noise textures, no large image assets, no per-frame redraw work.
    enum Wallpaper {
        /// Built-in static wallpapers, in the spirit of Apple Home's gradient
        /// wallpapers. Each is three opaque stops with a light and a dark
        /// variant. They never animate and use no image assets or blur, so
        /// they cost nothing per frame on the A8.
        enum Option: String, CaseIterable, Identifiable, Sendable {
            case daylight
            case dusk
            case sage
            case graphite
            case sand
            case coast
            case rose
            case alpine

            static let defaultsKey = "homeos.wallpaper"

            var id: String { rawValue }

            var title: String {
                switch self {
                case .daylight: return "Daylight"
                case .dusk: return "Dusk"
                case .sage: return "Sage"
                case .graphite: return "Graphite"
                case .sand: return "Sand"
                case .coast: return "Coast"
                case .rose: return "Rose"
                case .alpine: return "Alpine"
                }
            }

            var stops: [(color: DynamicColorValue, location: Double)] {
                let colors: [DynamicColorValue]
                switch self {
                case .daylight:
                    colors = [Colors.wallpaperTop, Colors.wallpaperMiddle, Colors.wallpaperBottom]
                case .dusk:
                    colors = [
                        DynamicColorValue(lightHex: "#E4DEF2", darkHex: "#120F24"),
                        DynamicColorValue(lightHex: "#F3EEF2", darkHex: "#17162A"),
                        DynamicColorValue(lightHex: "#F1E1DA", darkHex: "#261A1F")
                    ]
                case .sage:
                    colors = [
                        DynamicColorValue(lightHex: "#DDEBE3", darkHex: "#0C1A16"),
                        DynamicColorValue(lightHex: "#F1F0E8", darkHex: "#121C1B"),
                        DynamicColorValue(lightHex: "#E6E2D3", darkHex: "#1E1D16")
                    ]
                case .graphite:
                    colors = [
                        DynamicColorValue(lightHex: "#E6E7EA", darkHex: "#0E0F12"),
                        DynamicColorValue(lightHex: "#F2F2F2", darkHex: "#15161A"),
                        DynamicColorValue(lightHex: "#E3E1DE", darkHex: "#1C1B1A")
                    ]
                case .coast:
                    colors = [
                        DynamicColorValue(lightHex: "#B7DCEF", darkHex: "#092039"),
                        DynamicColorValue(lightHex: "#F8EFDF", darkHex: "#192E37"),
                        DynamicColorValue(lightHex: "#A9DEDA", darkHex: "#073032")
                    ]
                case .rose:
                    colors = [
                        DynamicColorValue(lightHex: "#E1D2F4", darkHex: "#261738"),
                        DynamicColorValue(lightHex: "#FFDCD5", darkHex: "#381D29"),
                        DynamicColorValue(lightHex: "#F6C6BD", darkHex: "#301716")
                    ]
                case .alpine:
                    colors = [
                        DynamicColorValue(lightHex: "#C1D2ED", darkHex: "#101731"),
                        DynamicColorValue(lightHex: "#E3E9FD", darkHex: "#1F2942"),
                        DynamicColorValue(lightHex: "#BFDCC7", darkHex: "#122A26")
                    ]
                case .sand:
                    colors = [
                        DynamicColorValue(lightHex: "#F2E6D6", darkHex: "#1E1712"),
                        DynamicColorValue(lightHex: "#F6F0E7", darkHex: "#1A1816"),
                        DynamicColorValue(lightHex: "#EBDCCB", darkHex: "#2A1D15")
                    ]
                }
                return zip(colors, [0.0, 0.5, 1.0]).map { ($0, $1) }
            }

            var linearGradient: LinearGradient {
                // A gentle diagonal reads as a room wash rather than three
                // stacked bands. It stays static: no animation and no image.
                LinearGradient(
                    gradient: Gradient(stops: stops.map { Gradient.Stop(color: $0.color.color, location: $0.location) }),
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }

        /// Default wallpaper stops (kept for callers that need a fixed gradient).
        static let stops: [(color: DynamicColorValue, location: Double)] = Option.daylight.stops

        /// Every stop of every built-in wallpaper, so contrast checks cover
        /// the worst case whichever wallpaper the owner picks.
        static let stopColors: [DynamicColorValue] = Option.allCases.flatMap { $0.stops.map(\.color) }

        /// The default static vertical wallpaper gradient.
        static var linearGradient: LinearGradient { Option.daylight.linearGradient }
    }

    // MARK: - Category accents

    /// A category accent pair. The columns are surface-dependent variants, not
    /// light/dark appearance variants: because active tiles remain bright in
    /// dark mode, the bright/light-surface variant is used for symbols drawn
    /// directly on a bright active tile even when the system appearance is
    /// dark. The dark-surface variant is used on dark material/off tiles and
    /// other dark neutral surfaces.
    struct CategoryAccent: Equatable, Sendable {
        /// Symbol/control cue on a bright active tile or light neutral surface.
        var onLightSurface: SRGBColor
        /// Symbol/control cue on a dark material/off tile or dark neutral surface.
        var onDarkSurface: SRGBColor

        init(lightSurfaceHex: String, darkSurfaceHex: String) {
            self.onLightSurface = .verified(hex: lightSurfaceHex)
            self.onDarkSurface = .verified(hex: darkSurfaceHex)
        }
    }

    /// Category accents are non-text symbol/control cues for the 22 pt tile
    /// symbol, detail iconography and small control emphasis — never full-tile
    /// fills and never essential text colors.
    enum Accents {
        /// Yellow/amber light accent.
        static let lights = CategoryAccent(lightSurfaceHex: "#A66A00", darkSurfaceHex: "#FFC640")
        /// Orange while heat is active or heat is commanded.
        static let climateHeating = CategoryAccent(lightSurfaceHex: "#B05100", darkSurfaceHex: "#FF9F0A")
        /// Blue for cooling action where supported.
        static let climateCooling = CategoryAccent(lightSurfaceHex: "#0057B8", darkSurfaceHex: "#64A7FF")
        /// Security and camera attention accent.
        static let securityCamera = CategoryAccent(lightSurfaceHex: "#0057B8", darkSurfaceHex: "#64A7FF")
        /// Greenish-teal plug accent.
        static let plugs = CategoryAccent(lightSurfaceHex: "#00736A", darkSurfaceHex: "#30C7B7")
        /// Non-category fallback.
        static let neutral = CategoryAccent(lightSurfaceHex: "#5C5A55", darkSurfaceHex: "#B8B7AF")

        /// Every documented category accent, for completeness tests.
        static let all: [CategoryAccent] = [
            lights, climateHeating, climateCooling, securityCamera, plugs, neutral
        ]
    }

    // MARK: - Semantic state colors

    /// State colors are cues, not complete messages: each is paired with a
    /// symbol and explicit text. Essential status words always use
    /// `textPrimary`/`textSecondary` rather than state-colored text.
    enum StateColors {
        /// Attention/degraded orange triangle/icon and small emphasis.
        static let warning = DynamicColorValue(lightHex: "#9A4E00", darkHex: "#FF9F0A")
        /// Error red and destructive/critical emphasis.
        static let critical = DynamicColorValue(lightHex: "#C40010", darkHex: "#FF6961")
        /// Offline/stale secondary grey text and symbols. Shares the
        /// `textSecondary` values, including its deliberately strengthened
        /// light increased-contrast variant (80% intensity, 7.39:1 on
        /// `tileOffFallback`); the muted staleness cue is carried by the
        /// explicit copy, so strengthening for legibility is safe.
        static let offlineStale = DynamicColorValue(
            light: .verified(hex: "#5C5A55"),
            dark: .verified(hex: "#B8B7AF"),
            lightIncreasedContrast: .verified(hex: "#4A4844"),
            darkIncreasedContrast: .verified(hex: "#B8B7AF")
        )
        /// Success check/icon and positive confirmation.
        static let success = DynamicColorValue(lightHex: "#1E7B34", darkHex: "#35C759")

        /// Every documented semantic state color, for completeness tests.
        static let all: [DynamicColorValue] = [warning, critical, offlineStale, success]
    }
}
