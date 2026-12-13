import CoreGraphics

/// The visual state of a device tile, following the state-precedence rules in
/// `docs/design/design-system.md` section 6.
///
/// `off` is the neutral treatment and deliberately covers off, unknown, stale,
/// unavailable and unreachable states: an offline lamp that was last known on
/// must not look like a currently glowing lamp. `pending` applies the
/// requested end-state treatment but keeps a visible unconfirmed cue until a
/// snapshot refresh confirms execution.
enum TileVisualState: Equatable, Sendable {
    /// Neutral treatment: off, unknown, stale, unavailable or unreachable.
    case off
    /// Confirmed current on/active state.
    case on
    /// Command executing with optimistic requested end state. Never presented
    /// as confirmed success; rolls back on failure.
    case pending(requestedActive: Bool)

    /// Whether the tile presents the bright active treatment. Pending states
    /// present their *requested* end state while remaining visibly unconfirmed.
    var presentsActive: Bool {
        switch self {
        case .off: return false
        case .on: return true
        case .pending(let requestedActive): return requestedActive
        }
    }

    var isPending: Bool {
        if case .pending = self { return true }
        return false
    }
}

/// A resolved tile fill. Materials are restricted to the owner-approved
/// surfaces — the off-tile fill is the only tile material — and material
/// layers must never be nested. The bright on-tile is a translucent color,
/// not a material layer.
enum TileFill: Equatable, Sendable {
    /// iPadOS 15 `thinMaterial`, used only for inactive/off tiles over the
    /// wallpaper when transparency is allowed.
    case thinMaterial
    /// A resolved solid or translucent color fill (alpha embedded).
    case color(SRGBColor)
}

/// The fully resolved visual treatment for one tile in one environment.
struct ResolvedTileBackground: Equatable, Sendable {
    var fill: TileFill
    /// Scrim overlaid on a material fill for the pressed state, when the fill
    /// itself cannot darken. Nil for color fills, which carry their own
    /// pressed variants.
    var pressedScrim: SRGBColor?
    var borderColor: SRGBColor
    var borderWidth: CGFloat
    /// Pending treatments keep the requested end-state fill but add this
    /// dashed unconfirmed cue until execution is confirmed or rolled back.
    var borderDashed: Bool
    var primaryText: SRGBColor
    var secondaryText: SRGBColor
}

/// Pure, testable resolution of the owner-mandated tile treatment, including
/// the Reduce Transparency and Increase Contrast fallback policy:
///
/// - `thinMaterial` off tiles are used only when transparency is allowed;
///   otherwise the opaque `tileOffFallback`/`tileOffPressedFallback` pair
///   replaces them.
/// - Under Reduce Transparency the active tile fill becomes opaque white
///   rather than preserving its normal alpha compositing; the pressed active
///   fill becomes the solid derived `tileOnPressedOpaqueFallback` so press
///   feedback never depends on motion or translucency.
/// - Increase Contrast uses opaque surfaces as well and replaces subtle edges
///   with the full-strength `tileOffBorder` hue at 1 pt. Reduce Transparency
///   alone uses a 0.5 pt `separator` edge.
/// - The two flags are evaluated independently and together.
enum TileFillPolicy {

    /// Pressed-material scrim. The groundwork requires a distinct "pressed
    /// material" treatment but does not serialize exact values for it; these
    /// scrims reuse the documented subtle-overlay magnitudes (matching the
    /// `tileOnBorder` alpha family) so no new color hues enter the system.
    /// Dark appearance lightens the dark material for visible feedback.
    static let pressedMaterialScrimLight = SRGBColor.black.withAlpha(0.08)
    static let pressedMaterialScrimDark = SRGBColor.white.withAlpha(0.10)

    static func resolve(
        state: TileVisualState,
        isPressed: Bool = false,
        appearance: ThemeAppearance,
        reduceTransparency: Bool,
        increaseContrast: Bool
    ) -> ResolvedTileBackground {
        // Increase Contrast must not rely on translucency, so it shares the
        // opaque-surface policy with Reduce Transparency. The flags remain
        // independent inputs and are validated both separately and together.
        let useOpaqueFills = reduceTransparency || increaseContrast
        let active = state.presentsActive

        let fill: TileFill
        var pressedScrim: SRGBColor?
        if active {
            if useOpaqueFills {
                if isPressed {
                    // The unpressed opaque active fill is plain white, so the
                    // pressed state needs its own visibly distinct *solid*
                    // color: `tileOnPressedOpaqueFallback` approximates the
                    // normal pressed-over-wallpaper composite without
                    // translucency, and stays distinct from the unpressed fill
                    // in every Reduce Transparency / Increase Contrast
                    // combination — including under Reduce Motion, where this
                    // fill change is the only press feedback.
                    fill = .color(
                        Theme.Colors.tileOnPressedOpaqueFallback.resolve(
                            for: appearance,
                            increaseContrast: increaseContrast
                        )
                    )
                } else {
                    fill = .color(.white)
                }
            } else {
                let token = isPressed ? Theme.Colors.tileOnPressed : Theme.Colors.tileOnFill
                fill = .color(token.resolve(for: appearance, increaseContrast: increaseContrast))
            }
        } else {
            if useOpaqueFills {
                let token = isPressed ? Theme.Colors.tileOffPressedFallback : Theme.Colors.tileOffFallback
                fill = .color(token.resolve(for: appearance, increaseContrast: increaseContrast))
            } else {
                fill = .thinMaterial
                if isPressed {
                    pressedScrim = appearance == .dark
                        ? pressedMaterialScrimDark
                        : pressedMaterialScrimLight
                }
            }
        }

        let borderColor: SRGBColor
        let borderWidth: CGFloat
        if increaseContrast {
            borderColor = Theme.Colors.tileOffBorderFullStrength.resolve(
                for: appearance,
                increaseContrast: true
            )
            borderWidth = Theme.Border.increaseContrastWidth
        } else if reduceTransparency {
            borderColor = Theme.Colors.separator.resolve(for: appearance)
            borderWidth = Theme.Border.hairlineWidth
        } else {
            borderColor = active
                ? Theme.Colors.tileOnBorder.resolve(for: appearance)
                : Theme.Colors.tileOffBorder.resolve(for: appearance)
            borderWidth = Theme.Border.hairlineWidth
        }

        // The bright active tile deliberately uses dark text in both
        // appearances. Increased Contrast resolves through the same tokens,
        // which matter for the off/neutral path: `textSecondary`'s light
        // increased-contrast variant is the deliberately strengthened
        // 7.39:1-on-fallback value.
        let primaryText = active
            ? Theme.Colors.tileOnTextPrimary.resolve(for: appearance)
            : Theme.Colors.textPrimary.resolve(for: appearance, increaseContrast: increaseContrast)
        let secondaryText = active
            ? Theme.Colors.tileOnTextSecondary.resolve(for: appearance)
            : Theme.Colors.textSecondary.resolve(for: appearance, increaseContrast: increaseContrast)

        return ResolvedTileBackground(
            fill: fill,
            pressedScrim: pressedScrim,
            borderColor: borderColor,
            borderWidth: borderWidth,
            borderDashed: state.isPending,
            primaryText: primaryText,
            secondaryText: secondaryText
        )
    }

    /// Resolves a category accent for a tile surface. Because active tiles
    /// remain bright in dark mode, the bright/light-surface variant is used on
    /// active tiles even when the system appearance is dark; off tiles follow
    /// the actual surface appearance of the material/fallback behind them.
    static func resolveAccent(
        _ accent: Theme.CategoryAccent,
        state: TileVisualState,
        appearance: ThemeAppearance
    ) -> SRGBColor {
        if state.presentsActive {
            return accent.onLightSurface
        }
        return appearance == .dark ? accent.onDarkSurface : accent.onLightSurface
    }
}
