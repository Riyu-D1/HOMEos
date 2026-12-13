import CoreGraphics

/// Central namespace for the owner-mandated HOMEos design-system constants.
///
/// Every value here is normative: it comes from `docs/design/design-system.md`
/// (owner-aligned groundwork). Product views must use these tokens instead of
/// scattering hard-coded spacing, radius, hit-target or motion literals.
///
/// The constants are pure Swift values with no SwiftUI dependency so they can
/// be verified in unit tests without rendering.
enum Theme {

    // MARK: - Layout grid and spacing (design-system.md section 4)

    enum Spacing {
        /// Base grid unit. All spacing derives from this unless explicitly listed.
        static let baseGrid: CGFloat = 8
        /// Dashboard and detail content inset.
        static let horizontalScreenMargin: CGFloat = 20
        /// Horizontal and vertical grid gaps between tiles.
        static let tileSpacing: CGFloat = 12
        /// Space between major sections.
        static let sectionSpacing: CGFloat = 28
        /// Tile internal padding.
        static let tileInternalPadding: CGFloat = 12
        /// Header-to-section-content spacing.
        static let headerToContent: CGFloat = 8
        /// Control row spacing inside detail views.
        static let controlRow: CGFloat = 12
        /// Minimum separation between adjacent filled/bordered controls.
        static let adjacentControlSeparation: CGFloat = 12
    }

    // MARK: - Corner radii (design-system.md section 4)

    enum Radius {
        /// Device/scene/media tile radius. Also reused for inner grouped panels
        /// so nested rounded shapes never introduce additional radius values.
        static let tile: CGFloat = 18
        /// Device detail surface/panel radius.
        static let detail: CGFloat = 28
        /// Large capsule slider/track shape radius. Exact owner value.
        static let pillSlider: CGFloat = 40
        /// Rectangular buttons and compact controls.
        static let button: CGFloat = 12
    }

    // MARK: - Hit targets (design-system.md section 4)

    enum HitTarget {
        /// Minimum hit target edge for every interactive element, including
        /// icon-only buttons. Hit areas must not overlap.
        static let minimum: CGFloat = 44
    }

    // MARK: - Tile metrics (design-system.md sections 4 and 6)

    enum Tile {
        /// Minimum tile width at standard Dynamic Type.
        static let minimumWidth: CGFloat = 168
        /// Minimum tile height at the default text size. Reserves a 22 pt icon
        /// row, a two-line `.headline` name area and a state row. Heights must
        /// grow with Dynamic Type; this is a floor, not a fixed height.
        static let minimumHeight: CGFloat = 124
        /// Preferred column counts on iPad-mini-sized full-width surfaces.
        /// These are owner caps, not merely arithmetic results: portrait stays
        /// at three columns even where a fourth narrow column would fit.
        static let preferredLandscapeColumns = 4
        static let preferredPortraitColumns = 3
        /// Tile capability symbol point size, fixed by the owner.
        static let symbolSize: CGFloat = 22
    }

    // MARK: - Detail and control metrics (design-system.md section 7)

    enum Detail {
        /// Primary capability symbol size in detail views.
        static let symbolSize: CGFloat = 32
        /// Outer padding of the detail surface.
        static let outerPadding: CGFloat = 20
        /// Spacing between major control groups in detail.
        static let controlGroupSpacing: CGFloat = 28
    }

    enum PillSlider {
        /// Default pill slider height.
        static let height: CGFloat = 64
        /// Horizontal inset inside the track.
        static let horizontalInset: CGFloat = 16
        /// Endpoint/primary symbol size where symbols are used.
        static let symbolSize: CGFloat = 32
        /// Minimum useful width; expands to the detail width.
        static let minimumWidth: CGFloat = 280
    }

    // MARK: - Pending indicator (design-system.md sections 6 and 12)
    //
    // The owner requires a progress ring/indicator plus concise pending copy
    // while a command is in flight, and forbids continuous decorative
    // animation. The pending indicator is therefore a *static* ring: no
    // spinning, no implied fractional progress — the in-flight honesty is
    // carried by the pending copy and accessibility value. These metrics are
    // deliberate component constants: smaller than the 22 pt capability
    // symbol so the ring reads as a quiet badge, not a primary cue.
    enum PendingIndicator {
        /// Diameter of the static in-flight ring badge.
        static let ringDiameter: CGFloat = 16
        /// Ring stroke width.
        static let ringLineWidth: CGFloat = 2
        /// Spacing between the ring and the pending label.
        static let ringToLabelSpacing: CGFloat = 8
    }

    // MARK: - Borders

    enum Border {
        /// Hairline/decorative border width used in the default appearance and
        /// for the Reduce Transparency separator edge.
        static let hairlineWidth: CGFloat = 0.5
        /// Full-strength border width required under Increase Contrast.
        static let increaseContrastWidth: CGFloat = 1
    }

    // MARK: - Motion (design-system.md section 10)

    /// Owner rule: no continuous animation. These constants bound the only
    /// allowed feedback motion. Reduce Motion removes scale/displacement and
    /// caps remaining opacity/color fades at `reducedMotionMaximumFadeDuration`.
    enum Motion {
        /// Exact press-feedback duration: `.easeOut(duration: 0.2)`.
        static let pressDuration: Double = 0.2
        /// Exact press-feedback scale: `scaleEffect(0.98)` on touch-down.
        static let pressScale: CGFloat = 0.98
        /// Short state cross-fades run 120–160 ms.
        static let crossFadeMinimumDuration: Double = 0.12
        static let crossFadeMaximumDuration: Double = 0.16
        /// Small non-looping confirmation transitions never exceed 200 ms.
        static let confirmationMaximumDuration: Double = 0.2
        /// Under Reduce Motion, remaining opacity/color fades last at most
        /// 100 ms and scale/slide/displacement effects are removed entirely.
        static let reducedMotionMaximumFadeDuration: Double = 0.1
    }
}
