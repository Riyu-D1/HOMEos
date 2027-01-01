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
    /// Timestamp of the long press that already opened the detail sheet. It
    /// suppresses only the button action produced by that same touch when the
    /// finger lifts; a later, separate tap is never swallowed.
    @State private var longPressDetailAt: Date?
    private static let longPressTapSuppressionWindow: TimeInterval = 0.75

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
        .onChange(of: tile.id) { _ in
            longPressDetailAt = nil
        }
        .onDisappear {
            longPressDetailAt = nil
        }
    }

    /// Offline/unavailable cards must not read as merely "off": they get a
    /// dashed edge and reduced body opacity on top of the status badge.
    private var isUnavailableCard: Bool {
        switch tile.availability {
        case .offline, .stale, .unsupported, .unknown: return true
        case .current: return false
        }
    }

    private var tileSurface: some View {
        ZStack(alignment: .topLeading) {
            bodyButton
                .opacity(isUnavailableCard ? 0.68 : 1)
            detailAffordance
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(
                    isUnavailableCard ? Theme.StateColors.offlineStale.color : Color.clear,
                    style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .contain)
    }

    private var bodyButton: some View {
        Button(action: performBodyAction) {
            tileBodyContent
        }
        .buttonStyle(.homeosTile(state: tile.visualState))
        .contentShape(TileBodyHitRegionShape(layoutDirection: layoutDirection))
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45)
                .onEnded { _ in
                    longPressDetailAt = Date()
                    opensDetail()
                }
        )
        .accessibilityLabel(tile.accessibilityLabel)
        .accessibilityValue(mediaAccessibilityValue ?? tile.accessibilityValue)
        .accessibilityHint(tile.accessibilityHint)
        .accessibilityIdentifier("shell.tile.body.\(tile.id.rawValue)")
    }

    private var tileBodyContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Reserves the owner-required 22 pt symbol row. The visible symbol
            // itself is supplied by the sibling detail affordance above.
            // Flexible space below it sits the name and state on the bottom
            // edge, which is how an Apple Home tile reads at a glance.
            HStack {
                Spacer(minLength: 0)
                if let badge = statusBadge {
                    Image(systemName: badge)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(textResolution.secondaryText.color)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: Theme.Tile.symbolSize + Theme.Spacing.baseGrid)
            Spacer(minLength: Theme.Spacing.headerToContent)
            if let mediaContent, let resolvedMediaContent = mediaContent(textResolution.secondaryText.color) {
                resolvedMediaContent
                Spacer()
                    .frame(height: 8)
            }
            Text(tile.device.name)
                .font(.headline)
                .foregroundColor(textResolution.primaryText.color)
                .lineLimit(nil)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
                .frame(height: 4)
            stateLine
        }
        .padding(Theme.Spacing.tileInternalPadding)
        .frame(
            maxWidth: .infinity,
            minHeight: Theme.Tile.minimumHeight + Theme.Spacing.horizontalScreenMargin,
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

    private var statusBadge: String? {
        switch tile.availability {
        case .offline: return "wifi.slash"
        case .stale: return "clock"
        case .unsupported, .unknown: return "questionmark.circle"
        case .current: return tile.isFavourite ? "star.fill" : nil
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
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(accentColor.color.opacity(tile.visualState.presentsActive ? 0.18 : 0.08)))
                    .padding(.top, Theme.Spacing.baseGrid)
                    .padding(.leading, Theme.Spacing.baseGrid)
            }
            .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(.shellDetailAffordance)
        .accessibilityLabel(tile.detailAccessibilityLabel)
        .accessibilityIdentifier("shell.tile.detail.\(tile.id.rawValue)")
    }

    private func performBodyAction() {
        if let longPressDetailAt {
            self.longPressDetailAt = nil
            if Date().timeIntervalSince(longPressDetailAt) < Self.longPressTapSuppressionWindow {
                // The same touch that triggered the long press is now lifting.
                return
            }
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
    @State private var measuredWidth: CGFloat = 0

    private var usesStackedButtons: Bool {
        TileGridLayout.isAccessibilityTextSize(sizeCategory) || measuredWidth < 280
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
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { measuredWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { newWidth in measuredWidth = newWidth }
            }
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
