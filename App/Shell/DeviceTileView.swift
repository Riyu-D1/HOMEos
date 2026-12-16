import SwiftUI
import HomeAppCore
import HomeCore

/// Reusable shell device tile. The tile body and the 22 pt detail symbol are
/// sibling controls. `TileBodyHitRegionShape` carves the detail affordance's exact
/// 44×44 pt target out of the body hit region rather than nesting buttons.
struct DeviceTileView: View {
    let tile: DeviceTilePresentation
    let actions: ShellActions
    let opensDetail: () -> Void
    /// Capability-specific shell media content. The color argument is the
    /// tile's already-resolved accessible secondary text color, so media status
    /// text remains truthful on active/bright fills without the media view
    /// owning tile-fill policy.
    let mediaContent: ((Color) -> AnyView?)?
    let mediaAccessibilityValue: String?
    let mediaStateText: String?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.layoutDirection) private var layoutDirection
    /// Set when a long press opened the detail, so the button's release
    /// does not also toggle power.
    @State private var longPressOpenedAt: Date?

    init(
        tile: DeviceTilePresentation,
        actions: ShellActions,
        opensDetail: @escaping () -> Void,
        mediaContent: ((Color) -> AnyView?)? = nil,
        mediaAccessibilityValue: String? = nil,
        mediaStateText: String? = nil
    ) {
        self.tile = tile
        self.actions = actions
        self.opensDetail = opensDetail
        self.mediaContent = mediaContent
        self.mediaAccessibilityValue = mediaAccessibilityValue
        self.mediaStateText = mediaStateText
    }

    private var appearance: ThemeAppearance {
        ThemeAppearance(colorScheme: colorScheme)
    }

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

    private var textResolution: ResolvedTileBackground {
        TileFillPolicy.resolve(
            state: tile.visualState,
            isPressed: false,
            appearance: appearance,
            reduceTransparency: reduceTransparency,
            increaseContrast: increaseContrast
        )
    }

    private var accentColor: SRGBColor {
        let accent: Theme.CategoryAccent
        switch tile.accentCategory {
        case .lights:
            accent = Theme.Accents.lights
        case .climateHeating:
            accent = Theme.Accents.climateHeating
        case .climateCooling:
            accent = Theme.Accents.climateCooling
        case .securityCamera:
            accent = Theme.Accents.securityCamera
        case .plugs:
            accent = Theme.Accents.plugs
        case .neutral:
            accent = Theme.Accents.neutral
        }
        return TileFillPolicy.resolveAccent(accent, state: tile.visualState, appearance: appearance)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            tileSurface
            if let error = tile.commandError, let presentation = tile.commandErrorPresentation {
                CommandErrorNotice(
                    presentation: presentation,
                    retry: presentation.canRetry ? {
                        _ = actions.submitCommand(error.command, on: error.deviceID)
                    } : nil,
                    dismiss: {
                        actions.clearCommandError(for: error.key)
                    }
                )
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var tileSurface: some View {
        ZStack(alignment: .topLeading) {
            bodyButton
            detailAffordance
        }
        .accessibilityElement(children: .contain)
    }

    private var bodyButton: some View {
        Button(action: performBodyAction) {
            tileBodyContent
        }
        .buttonStyle(.homeosTile(state: tile.visualState))
        .contentShape(TileBodyHitRegionShape(layoutDirection: layoutDirection))
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                longPressOpenedAt = Date()
                opensDetail()
            }
        )
        .accessibilityAction(named: "Show controls", opensDetail)
        .accessibilityLabel(tile.accessibilityLabel)
        .accessibilityValue(mediaAccessibilityValue ?? tile.accessibilityValue)
        .accessibilityHint(tile.accessibilityHint)
        .accessibilityIdentifier("shell.tile.body.\(tile.id.rawValue)")
    }

    private var tileBodyContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Reserves the owner-required 22 pt symbol row. The visible symbol
            // itself is supplied by the sibling detail affordance above.
            Color.clear
                .frame(height: Theme.Tile.symbolSize)
            Spacer()
                .frame(height: 10)
            if let mediaContent, let resolvedMediaContent = mediaContent(textResolution.secondaryText.color) {
                resolvedMediaContent
                Spacer()
                    .frame(height: 10)
            }
            Text(tile.device.name)
                .font(.headline)
                .foregroundColor(textResolution.primaryText.color)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
                .frame(height: 4)
            stateLine
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(
            maxWidth: .infinity,
            minHeight: Theme.Tile.minimumHeight,
            alignment: .topLeading
        )
    }

    @ViewBuilder
    private var stateLine: some View {
        if case .pending(let requestedActive) = tile.visualState {
            TilePendingOverlay(
                turningOn: requestedActive,
                foreground: textResolution.secondaryText
            )
        } else {
            Text(mediaStateText ?? tile.stateText)
                .font(.callout)
                .foregroundColor(textResolution.secondaryText.color)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var detailAffordance: some View {
        Button(action: opensDetail) {
            ZStack(alignment: .topLeading) {
                Color.clear
                Image(spec: tile.symbolSpec, isActive: tile.visualState.presentsActive)
                    .symbolRenderingMode(tile.symbolSpec.renderingGuidance.renderingMode)
                    .font(.system(size: Theme.Tile.symbolSize))
                    .foregroundColor(accentColor.color)
                    .padding(.top, Theme.Spacing.tileInternalPadding)
                    .padding(.leading, Theme.Spacing.tileInternalPadding)
            }
            .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.shellDetailAffordance)
        .accessibilityLabel(tile.detailAccessibilityLabel)
        .accessibilityIdentifier("shell.tile.detail.\(tile.id.rawValue)")
    }

    private func performBodyAction() {
        if let longPressOpenedAt, Date().timeIntervalSince(longPressOpenedAt) < 1 {
            self.longPressOpenedAt = nil
            return
        }
        switch tile.bodyAction {
        case .power(let command):
            if let outcome = actions.submitCommand(command, on: tile.id) {
                switch outcome {
                case .duplicate:
                    // The pending overlay is already visible. HomeStore's
                    // duplicate outcome is the duplicate-prevention path; no
                    // second command and no new error are produced here.
                    break
                case .started, .confirmationRequired, .invalid, .unavailable:
                    // `confirmationRequired` is unreachable for power, while
                    // invalid/unavailable are already represented structurally
                    // in HomeStore.commandErrors for the error notice.
                    break
                }
            }
        case .detail:
            opensDetail()
        }
    }
}

/// Structured, non-secret command failure notice. Adapter error details stay
/// out of normal UI; retry/dismiss act on the stored command outcome.
struct CommandErrorNotice: View {
    let presentation: CommandErrorPresentation
    let retry: (() -> Void)?
    let dismiss: () -> Void

    @Environment(\.sizeCategory) private var sizeCategory

    private var usesStackedButtons: Bool {
        TileGridLayout.isAccessibilityTextSize(sizeCategory)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .top, spacing: Theme.Spacing.headerToContent) {
                Image(systemName: SymbolCatalog.status.criticalUnsupported.activeName)
                    .foregroundColor(Theme.StateColors.critical.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(presentation.title)
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    Text(presentation.message)
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            if usesStackedButtons {
                VStack(spacing: Theme.Spacing.headerToContent) {
                    buttons
                }
            } else {
                HStack(spacing: Theme.Spacing.adjacentControlSeparation) {
                    buttons
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(Theme.Colors.surface.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
        )
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private var buttons: some View {
        if let retry {
            Button("Retry", action: retry)
                .buttonStyle(.shellSecondary)
                .accessibilityIdentifier("shell.commandError.retry")
        }
        Button("Dismiss", action: dismiss)
            .buttonStyle(.shellSecondary)
            .accessibilityIdentifier("shell.commandError.dismiss")
    }
}
