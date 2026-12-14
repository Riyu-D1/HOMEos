import SwiftUI

/// Button style for the small leading/top detail affordance. It uses the same
/// bounded press timing/scale policy as tile presses without drawing a second
/// tile background or material inside the tile.
struct DetailAffordanceButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(
                PressFeedbackScale.resolve(
                    isPressed: configuration.isPressed,
                    reduceMotion: reduceMotion
                )
            )
            .opacity(configuration.isPressed ? 0.65 : 1)
            .animation(
                PressFeedbackTiming.resolve(reduceMotion: reduceMotion).animation,
                value: configuration.isPressed
            )
    }
}

/// A truthful capability-driven device tile.
///
/// The tile's body and detail affordance are siblings in a `ZStack`; the detail
/// button is not nested inside the body button. The body button uses an
/// L-shaped hit region that excludes the detail affordance's leading/top
/// 44×44 pt target, so their effective hit areas do not overlap.
struct DeviceTileView: View {
    let presentation: DeviceTilePresentation
    let powerAction: () -> Void
    let detailAction: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.layoutDirection) private var layoutDirection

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

    private var tileResolution: ResolvedTileBackground {
        TileFillPolicy.resolve(
            state: presentation.visualState,
            isPressed: false,
            appearance: ThemeAppearance(colorScheme: colorScheme),
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
    }

    private var accentColor: SRGBColor {
        TileFillPolicy.resolveAccent(
            presentation.accent,
            state: presentation.visualState,
            appearance: ThemeAppearance(colorScheme: colorScheme)
        )
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            accessibleBodyButton
            detailButton
        }
        .frame(maxWidth: .infinity, minHeight: Theme.Tile.minimumHeight, alignment: .topLeading)
    }

    // MARK: Body control

    private var baseBodyButton: some View {
        Button(action: performBodyAction) {
            tileContent
                .padding(Theme.Spacing.tileInternalPadding)
                .frame(maxWidth: .infinity, minHeight: Theme.Tile.minimumHeight, alignment: .topLeading)
        }
        .buttonStyle(.homeosTile(state: presentation.visualState))
        .contentShape(TileBodyHitRegionShape(layoutDirection: layoutDirection))
        .disabled(!presentation.isBodyActionEnabled)
        .accessibilityLabel(Text(presentation.accessibility.bodyLabel))
        .accessibilityValue(Text(presentation.accessibility.bodyValue))
    }

    @ViewBuilder
    private var accessibleBodyButton: some View {
        if let hint = presentation.accessibility.bodyHint {
            baseBodyButton.accessibilityHint(Text(hint))
        } else {
            baseBodyButton
        }
    }

    private func performBodyAction() {
        if presentation.bodyOpensDetail {
            detailAction()
        } else if presentation.isQuickPowerEnabled {
            powerAction()
        }
    }

    // MARK: Detail affordance (sibling, not nested)

    private var detailButton: some View {
        Button(action: detailAction) {
            Image(systemName: presentation.symbolName)
                .font(.system(size: Theme.Tile.symbolSize))
                .symbolRenderingMode(.monochrome)
                .foregroundColor(accentColor.color)
                .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(DetailAffordanceButtonStyle())
        .accessibilityLabel(Text(presentation.accessibility.detailLabel))
    }

    // MARK: Tile content

    private var tileContent: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(spacing: Theme.Spacing.headerToContent) {
                // The detail button is visually positioned over the outer
                // tile's leading/top 44 pt square. This transparent reserve
                // keeps trailing status symbols clear of it. Its width is the
                // part of that square still inside the padded content box.
                Color.clear
                    .frame(
                        width: max(0, Theme.HitTarget.minimum - Theme.Spacing.tileInternalPadding),
                        height: Theme.Tile.symbolSize
                    )
                Spacer(minLength: 0)
                statusSymbol
            }
            .frame(height: Theme.Tile.symbolSize)

            Text(presentation.name)
                .font(.headline)
                .foregroundColor(tileResolution.primaryText.color)
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44, alignment: .topLeading)

            stateLine

            if let errorText = presentation.errorText {
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.headerToContent) {
                    Image(systemName: SymbolCatalog.status.warningDegraded.activeName)
                        .font(.footnote)
                        .foregroundColor(Theme.StateColors.critical.color)
                        .accessibilityHidden(true)
                    Text(errorText)
                        .font(.footnote)
                        .foregroundColor(tileResolution.secondaryText.color)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var stateLine: some View {
        if case .pending(let requestedActive) = presentation.visualState {
            TilePendingOverlay(turningOn: requestedActive, foreground: tileResolution.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text(presentation.stateText)
                .font(.callout)
                .foregroundColor(tileResolution.secondaryText.color)
                .multilineTextAlignment(.leading)
                // Availability/staleness wording is essential truth, so unlike
                // the two-line device-name affordance it may wrap further at
                // large Dynamic Type sizes instead of truncating away the
                // uncertainty or updated-time context.
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var statusSymbol: some View {
        switch presentation.powerPresentation.status {
        case .offline:
            Image(systemName: SymbolCatalog.status.connectivityOffline.activeName)
                .font(.callout)
                .foregroundColor(Theme.StateColors.offlineStale.color)
                .accessibilityHidden(true)
        case .stale:
            Image(systemName: SymbolCatalog.status.staleHistoryDelayed.activeName)
                .font(.callout)
                .foregroundColor(Theme.StateColors.offlineStale.color)
                .accessibilityHidden(true)
        case .unknown:
            Image(systemName: SymbolCatalog.status.unknownFallback.activeName)
                .font(.callout)
                .foregroundColor(Theme.StateColors.offlineStale.color)
                .accessibilityHidden(true)
        case .unsupported, .pending, .off, .on:
            EmptyView()
        }
    }
}
