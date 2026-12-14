import SwiftUI
import HomeAppCore
import HomeCore

/// Vertically scrolling Home dashboard surface.
///
/// The view is deliberately presentation-driven: all sorting, grouping,
/// capability decisions and user-visible value formatting are already present
/// in `DashboardPresentation`. Actions are injected composition hooks. Power
/// actions therefore remain on the caller's `HomeStore` command path and detail
/// presentation can be supplied by the future detail-controls component without
/// this dashboard inventing a placeholder detail screen.
struct HomeDashboardView: View {
    let presentation: DashboardPresentation
    let focusedRoomID: RoomID?
    let powerAction: (DeviceTilePresentation) -> Void
    let detailAction: (DeviceID) -> Void
    let reservedOverlayHeight: CGFloat

    @Environment(\.sizeCategory) private var sizeCategory

    init(
        presentation: DashboardPresentation,
        focusedRoomID: RoomID? = nil,
        reservedOverlayHeight: CGFloat = DashboardCompositionLayout.defaultReservedOverlayHeight,
        powerAction: @escaping (DeviceTilePresentation) -> Void,
        detailAction: @escaping (DeviceID) -> Void
    ) {
        self.presentation = presentation
        self.focusedRoomID = focusedRoomID
        self.reservedOverlayHeight = reservedOverlayHeight
        self.powerAction = powerAction
        self.detailAction = detailAction
    }

    var body: some View {
        GeometryReader { geometry in
            let orientation: TileGridOrientation = geometry.size.width >= geometry.size.height ? .landscape : .portrait
            let isAccessibilityText = TileGridLayout.isAccessibilityTextSize(sizeCategory)
            let tileColumns = TileGridLayout.columnCount(
                availableWidth: geometry.size.width,
                orientation: orientation,
                isAccessibilityTextSize: isAccessibilityText
            )
            let summaryColumns = DashboardSummaryLayout.columnCount(
                availableWidth: geometry.size.width,
                isAccessibilityTextSize: isAccessibilityText
            )

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                        summaryGrid(columns: summaryColumns)
                        favouritesSection(columns: tileColumns)
                        roomSections(columns: tileColumns)
                    }
                    .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                    .padding(.top, Theme.Spacing.baseGrid)
                    // Invisible composition space only. A future Ask HOMEos bar
                    // will supply or measure its real overlay height; no fake
                    // bar is rendered by this component. Padding (rather than a
                    // spacer row) makes the reservation exactly the required
                    // inset instead of adding another section-spacing gap.
                    .padding(
                        .bottom,
                        DashboardCompositionLayout.bottomContentInset(
                            safeAreaBottom: geometry.safeAreaInsets.bottom,
                            overlayHeight: reservedOverlayHeight
                        )
                    )
                }
                .onAppear {
                    scrollToFocusedRoom(proxy: proxy)
                }
                .onChange(of: focusedRoomID) { _ in
                    scrollToFocusedRoom(proxy: proxy)
                }
            }
        }
        .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        .navigationTitle("Home")
    }

    // MARK: Summary capsules

    private func summaryGrid(columns: Int) -> some View {
        LazyVGrid(
            columns: gridColumns(count: columns),
            alignment: .leading,
            spacing: Theme.Spacing.tileSpacing
        ) {
            ForEach(presentation.summaryCapsules) { capsule in
                summaryCapsuleView(capsule)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func summaryCapsuleView(_ capsule: DashboardSummaryCapsule) -> some View {
        HStack(spacing: Theme.Spacing.headerToContent) {
            Image(systemName: capsule.symbolName)
                .font(.callout)
                .foregroundColor(summaryColor(for: capsule.emphasis))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(capsule.title)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                Text(capsule.value)
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.Spacing.tileInternalPadding)
        .padding(.vertical, Theme.Spacing.headerToContent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Capsule()
                .fill(Theme.Colors.surface.color)
                .overlay(
                    Capsule()
                        .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
                )
        )
        .accessibilityElement(children: .combine)
    }

    private func summaryColor(for emphasis: DashboardSummaryEmphasis) -> Color {
        switch emphasis {
        case .neutral:
            return Theme.Colors.textSecondary.color
        case .success:
            return Theme.StateColors.success.color
        case .warning:
            return Theme.StateColors.warning.color
        }
    }

    // MARK: Sections and grids

    private func favouritesSection(columns: Int) -> some View {
        dashboardSection(
            title: presentation.favourites.title,
            count: presentation.favourites.tiles.count,
            emptyText: "No favourite devices yet.",
            tiles: presentation.favourites.tiles,
            columns: columns
        )
    }

    private func roomSections(columns: Int) -> some View {
        ForEach(presentation.roomSections) { section in
            dashboardSection(
                title: section.title,
                count: section.tiles.count,
                emptyText: "No devices in \(section.title) yet.",
                tiles: section.tiles,
                columns: columns
            )
            .id(section.id)
        }
    }

    private func dashboardSection(
        title: String,
        count: Int,
        emptyText: String,
        tiles: [DeviceTilePresentation],
        columns: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            sectionHeader(title: title, count: count)
            if tiles.isEmpty {
                Text(emptyText)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isStaticText)
            } else {
                tileGrid(tiles: tiles, columns: columns)
            }
        }
    }

    private func sectionHeader(title: String, count: Int) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
            Spacer(minLength: Theme.Spacing.headerToContent)
            Text("\(count)")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
        }
        .accessibilityElement(children: .combine)
    }

    private func tileGrid(tiles: [DeviceTilePresentation], columns: Int) -> some View {
        LazyVGrid(
            columns: gridColumns(count: columns),
            alignment: .leading,
            spacing: Theme.Spacing.tileSpacing
        ) {
            ForEach(tiles) { tile in
                DeviceTileView(
                    presentation: tile,
                    powerAction: { powerAction(tile) },
                    detailAction: { detailAction(tile.id) }
                )
            }
        }
    }

    private func gridColumns(count: Int) -> [GridItem] {
        Array(
            repeating: GridItem(.flexible(minimum: 0), spacing: Theme.Spacing.tileSpacing),
            count: max(1, count)
        )
    }

    // MARK: Room focus

    private func scrollToFocusedRoom(proxy: ScrollViewProxy) {
        guard let focusedRoomID else { return }
        let key = RoomGroupKey.room(focusedRoomID)
        guard presentation.roomSections.contains(where: { $0.key == key }) else { return }
        // This is a user-initiated navigation correction, not decorative
        // scroll-jacking. No custom continuous or repeated animation is used.
        proxy.scrollTo(key, anchor: .top)
    }
}

#if DEBUG
struct HomeDashboardView_Previews: PreviewProvider {
    static var previews: some View {
        let favouriteIDs: Set<DeviceID> = [SampleHomeData.kitchenLampOn.id]
        let presentation = DashboardPresenter.makePresentation(
            devices: SampleHomeData.devices,
            rooms: SampleHomeData.rooms,
            favouriteDeviceIDs: favouriteIDs,
            pendingCommands: [:],
            commandErrors: [:],
            adapterHealth: SampleHomeData.adapterHealth,
            integrations: SampleHomeData.integrations,
            locale: Locale(identifier: "en_US")
        )
        NavigationView {
            HomeDashboardView(
                presentation: presentation,
                powerAction: { _ in },
                detailAction: { _ in }
            )
        }
        .navigationViewStyle(DoubleColumnNavigationViewStyle())
        .previewDisplayName("Sample dashboard")
    }
}
#endif
