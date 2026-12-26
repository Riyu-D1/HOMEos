import SwiftUI
import HomeAppCore
import HomeCore

/// Width-adaptive lazy tile grid. Column count is pure `TileGridLayout` math
/// driven by the actual measured detail width, never device-frame assumptions;
/// accessibility Dynamic Type sizes are exactly one column.
struct DeviceGridView: View {
    let tiles: [DeviceTilePresentation]
    let availableWidth: CGFloat
    let orientation: TileGridOrientation
    let actions: ShellActions
    let opensDetail: (DeviceID) -> Void
    let ringMediaCoordinator: RingMediaCoordinator?

    @Environment(\.sizeCategory) private var sizeCategory

    init(
        tiles: [DeviceTilePresentation],
        availableWidth: CGFloat,
        orientation: TileGridOrientation,
        actions: ShellActions,
        opensDetail: @escaping (DeviceID) -> Void,
        ringMediaCoordinator: RingMediaCoordinator? = nil
    ) {
        self.tiles = tiles
        self.availableWidth = availableWidth
        self.orientation = orientation
        self.actions = actions
        self.opensDetail = opensDetail
        self.ringMediaCoordinator = ringMediaCoordinator
    }

    private var columnCount: Int {
        TileGridLayout.columnCount(
            availableWidth: availableWidth,
            orientation: orientation,
            isAccessibilityTextSize: TileGridLayout.isAccessibilityTextSize(sizeCategory)
        )
    }

    var body: some View {
        LazyVGrid(
            columns: Array(
                repeating: GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: Theme.Spacing.tileSpacing, alignment: .top),
                count: columnCount
            ),
            spacing: Theme.Spacing.tileSpacing
        ) {
            ForEach(tiles) { tile in
                if let ringMediaCoordinator,
                   RingMediaEligibility.supportsSnapshot(device: tile.device, explicitIntegrationKind: tile.integrationKind) {
                    RingCameraDeviceTileView(
                        tile: tile,
                        actions: actions,
                        opensDetail: { opensDetail(tile.id) },
                        mediaCoordinator: ringMediaCoordinator
                    )
                } else {
                    DeviceTileView(
                        tile: tile,
                        actions: actions,
                        opensDetail: { opensDetail(tile.id) }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
    }
}

/// Semantic room/favourites section with truthful count and empty copy.
struct DeviceSectionView: View {
    let section: DeviceSectionPresentation
    let availableWidth: CGFloat
    let orientation: TileGridOrientation
    let actions: ShellActions
    let opensDetail: (DeviceID) -> Void
    let ringMediaCoordinator: RingMediaCoordinator?

    init(
        section: DeviceSectionPresentation,
        availableWidth: CGFloat,
        orientation: TileGridOrientation,
        actions: ShellActions,
        opensDetail: @escaping (DeviceID) -> Void,
        ringMediaCoordinator: RingMediaCoordinator? = nil
    ) {
        self.section = section
        self.availableWidth = availableWidth
        self.orientation = orientation
        self.actions = actions
        self.opensDetail = opensDetail
        self.ringMediaCoordinator = ringMediaCoordinator
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.headerToContent) {
                Text(section.title)
                    .font(.title3.weight(.bold))
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .accessibilityAddTraits(.isHeader)
                    .layoutPriority(1)
                    .fixedSize(horizontal: false, vertical: true)
                if section.tiles.count > 1 {
                    Text(section.countText)
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let emptyText = section.emptyText {
                Text(emptyText)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, Theme.Spacing.headerToContent)
                    .accessibilityIdentifier("shell.section.empty.\(section.id)")
            } else {
                DeviceGridView(
                    tiles: section.tiles,
                    availableWidth: availableWidth,
                    orientation: orientation,
                    actions: actions,
                    opensDetail: opensDetail,
                    ringMediaCoordinator: ringMediaCoordinator
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.section.\(section.id)")
    }
}

struct SummaryCapsulesView: View {
    let capsules: [SummaryCapsulePresentation]
    let availableWidth: CGFloat

    @Environment(\.sizeCategory) private var sizeCategory

    private var useSingleColumn: Bool {
        TileGridLayout.isAccessibilityTextSize(sizeCategory) || availableWidth < 420
    }

    var body: some View {
        LazyVGrid(
            columns: useSingleColumn
                ? [GridItem(.flexible(minimum: 0, maximum: .infinity), spacing: Theme.Spacing.tileSpacing, alignment: .top)]
                : [GridItem(.adaptive(minimum: Theme.Tile.minimumWidth, maximum: .infinity), spacing: Theme.Spacing.tileSpacing, alignment: .top)],
            spacing: Theme.Spacing.tileSpacing
        ) {
            ForEach(capsules) { capsule in
                SummaryCapsuleView(capsule: capsule, compact: availableWidth < TileGridLayout.minimumDetailWidth(forColumns: 4))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shell.dashboard.summary")
    }
}

struct SummaryCapsuleView: View {
    let capsule: SummaryCapsulePresentation
    let compact: Bool

    private var iconColor: Color {
        switch capsule.tone {
        case .neutral:
            return Theme.Colors.textSecondary.color
        case .success:
            return Theme.StateColors.success.color
        case .warning:
            return Theme.StateColors.warning.color
        case .critical:
            return Theme.StateColors.critical.color
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .center, spacing: Theme.Spacing.headerToContent) {
                Image(systemName: capsule.systemImageName)
                    .symbolRenderingMode(.monochrome)
                    .foregroundColor(iconColor)
                    .frame(minWidth: 24, minHeight: 24)
                    .accessibilityHidden(true)
                Text(capsule.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Text(capsule.valueText)
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            if let detail = capsule.detailText {
                Text(detail)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Theme.Spacing.tileInternalPadding)
        .padding(.vertical, compact ? Theme.Spacing.baseGrid : Theme.Spacing.tileInternalPadding)
        .frame(maxWidth: .infinity, minHeight: compact ? 88 : 120, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .fill(Theme.Colors.surface.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("shell.summary.\(capsule.kind.rawValue)")
    }
}
