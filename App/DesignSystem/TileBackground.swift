import SwiftUI

/// Reusable tile background treatment implementing `TileFillPolicy` as a
/// SwiftUI modifier.
///
/// The treatment renders exactly one fill layer inside the owner-mandated
/// 18 pt continuous tile shape:
///
/// - active/on: translucent `tileOnFill` (or opaque white under Reduce
///   Transparency / Increase Contrast) — a color fill, never a material;
/// - off/neutral: `thinMaterial` when transparency is allowed, otherwise the
///   opaque `tileOffFallback`;
/// - pressed: the pressed fill variant, or a subtle scrim over material;
/// - pending/optimistic: the requested end-state fill plus a dashed border as
///   the unconfirmed cue, until execution confirms or rolls back.
///
/// Material use is restricted as documented: the off-tile fill is the only
/// tile material and materials are never nested — this modifier renders at
/// most one material layer and must not be composed with other material
/// backgrounds. Tiles use fill plus the subtle border rather than decorative
/// shadows.
struct TileBackgroundModifier: ViewModifier {
    let state: TileVisualState
    var isPressed: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// SwiftUI's native `colorSchemeContrast` environment exists since iOS 13
    /// and reflects the system's Increase Contrast accessibility setting, so
    /// no UIKit bridge or root installation step is required.
    private var increaseContrast: Bool {
        switch colorSchemeContrast {
        case .increased:
            return true
        case .standard:
            return false
        @unknown default:
            return false
        }
    }

    /// Dash pattern for the pending/optimistic unconfirmed cue. The pattern
    /// shape is a rendering detail rather than an owner token; the cue's
    /// color and width still come from the resolved policy border.
    private static let pendingDashPattern: [CGFloat] = [6, 4]

    var resolution: ResolvedTileBackground {
        TileFillPolicy.resolve(
            state: state,
            isPressed: isPressed,
            appearance: ThemeAppearance(colorScheme: colorScheme),
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
    }

    func body(content: Content) -> some View {
        let resolved = resolution
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
        content
            .background(
                ZStack {
                    switch resolved.fill {
                    case .thinMaterial:
                        shape.fill(.thinMaterial)
                    case .color(let color):
                        shape.fill(color.color)
                    }
                    if let scrim = resolved.pressedScrim {
                        shape.fill(scrim.color)
                    }
                    shape.strokeBorder(
                        resolved.borderColor.color,
                        style: StrokeStyle(
                            lineWidth: resolved.borderWidth,
                            dash: resolved.borderDashed ? Self.pendingDashPattern : []
                        )
                    )
                }
            )
    }
}

extension View {
    /// Applies the reusable HOMEos tile background treatment for the given
    /// visual state. Tiles using this modifier must not add another material
    /// or shadowed background behind it.
    func tileBackground(state: TileVisualState, isPressed: Bool = false) -> some View {
        modifier(TileBackgroundModifier(state: state, isPressed: isPressed))
    }
}
