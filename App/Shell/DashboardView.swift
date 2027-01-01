import SwiftUI
import HomeAppCore
import HomeCore
import UIKit

/// Pure assistive/copy policy for dashboard room jumps. The announcement is
/// deliberately short and truthful even if the visual jump itself is instant
/// under Reduce Motion.
enum DashboardAccessibility {
    static func roomJumpAnnouncement(
        focusRoom: RoomGroupKey?,
        presentation: DashboardPresentation
    ) -> String {
        guard let focusRoom,
              let section = presentation.rooms.first(where: { $0.key == focusRoom }) else {
            return "Showing Dashboard"
        }
        return "Showing \(section.title)"
    }

    static func disablesScrollAnimation(reduceMotion: Bool) -> Bool {
        reduceMotion
    }
}

extension DeviceSectionPresentation {
    func columnSpan(_ columns: Int) -> Int {
        tiles.isEmpty ? columns : min(tiles.count, columns)
    }
}

extension DashboardPresentation {
    /// Room-section rows for the focused room view. When a room is selected in
    /// the sidebar, that room's section is expanded to its full inventory
    /// (including its favourite devices) and is never hidden as
    /// "only favourites remain".
    func rowsForDisplay(columns: Int, focusRoom: RoomGroupKey?) -> [[DeviceSectionPresentation]] {
        guard let focusRoom else { return sectionRows(columns: columns) }
        let matchingRoom = rooms.first { $0.key == focusRoom }
        let favouriteTilesInRoom = favourites.tiles.filter { tile in
            switch focusRoom {
            case .room(let roomID): return tile.device.roomID == roomID
            case .unassigned: return tile.device.roomID == nil
            }
        }
        var fullTiles: [DeviceTilePresentation] = []
        var seen = Set<DeviceID>()
        for tile in (matchingRoom?.tiles ?? []) + favouriteTilesInRoom where seen.insert(tile.id).inserted {
            fullTiles.append(tile)
        }
        let expanded = DeviceSectionPresentation(
            key: focusRoom,
            title: matchingRoom?.title ?? "Room",
            countText: fullTiles.count == 1 ? "1 device" : "\(fullTiles.count) devices",
            emptyText: fullTiles.isEmpty ? (matchingRoom?.emptyText ?? "No devices in this room yet.") : nil,
            footnoteText: matchingRoom?.footnoteText,
            tiles: fullTiles,
            onlyFavouritesRemain: false,
            explicitID: matchingRoom?.explicitID ?? ShellPresentationFactory.sectionID(for: focusRoom)
        )
        let updatedRooms = rooms.map { $0.key == focusRoom ? expanded : $0 }
        let rebuilt = DashboardPresentation(
            capsules: capsules,
            cameraTiles: cameraTiles,
            favourites: favourites,
            rooms: updatedRooms,
            emptyText: emptyText,
            sampleNotice: sampleNotice
        )
        return rebuilt.sectionRows(columns: columns)
    }

    func sectionRows(columns: Int) -> [[DeviceSectionPresentation]] {
        var rows: [[DeviceSectionPresentation]] = []
        var remaining = 0
        for section in [favourites] + rooms where !section.onlyFavouritesRemain {
            let span = section.columnSpan(columns)
            if span > remaining {
                rows.append([])
                remaining = columns
            }
            rows[rows.count - 1].append(section)
            remaining -= span
        }
        return rows
    }
}

/// Vertically scrolling Home dashboard. Room sidebar selections keep this full
/// dashboard in place and move the scroll position to the requested room
/// section rather than replacing it with a room-only mental model.
struct DashboardView: View {
    let presentation: DashboardPresentation
    let focusRoom: RoomGroupKey?
    let gridOrientation: TileGridOrientation
    let actions: ShellActions
    let opensDetail: (DeviceID) -> Void
    let ringMediaCoordinator: RingMediaCoordinator?
    var openIntegrations: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.sizeCategory) private var sizeCategory
    @State private var lastAnnouncedScrollTarget: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: gridOrientation == .portrait ? 3 * Theme.Spacing.baseGrid : Theme.Spacing.sectionSpacing) {
                        if presentation.emptyText != nil {
                            // One clear setup state instead of empty summaries,
                            // empty Favourites and empty rooms stacked together.
                            VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                                Text(presentation.emptyText ?? "")
                                    .font(.body)
                                    .foregroundColor(Theme.Colors.textSecondary.color)
                                    .fixedSize(horizontal: false, vertical: true)
                                if let openIntegrations {
                                    Button("Set up integrations", action: openIntegrations)
                                        .buttonStyle(.shellPrimary)
                                        .accessibilityIdentifier("shell.dashboard.empty.setup")
                                }
                            }
                            .padding(Theme.Detail.outerPadding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                    .fill(Theme.Colors.surface.color)
                            )
                            .accessibilityIdentifier("shell.dashboard.empty")
                            .id("shell.dashboard.top")
                        } else {
                            SummaryCapsulesView(
                                capsules: presentation.capsules,
                                availableWidth: geometry.size.width
                            )
                            .id("shell.dashboard.top")

                            if !presentation.cameraTiles.isEmpty {
                                RingCameraRowView(
                                    tiles: presentation.cameraTiles,
                                    availableWidth: geometry.size.width,
                                    orientation: gridOrientation,
                                    actions: actions,
                                    opensDetail: opensDetail,
                                    ringMediaCoordinator: ringMediaCoordinator
                                )
                            }

                            sections(width: geometry.size.width)
                        }

                        if let sampleNotice = presentation.sampleNotice {
                            Text(sampleNotice)
                                .font(.footnote)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(Theme.Spacing.tileInternalPadding)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                        .fill(Theme.Colors.surface.color)
                                )
                                .accessibilityIdentifier("shell.dashboard.sampleNotice")
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                    .padding(.top, Theme.Spacing.horizontalScreenMargin)
                    .padding(.bottom, Theme.Spacing.sectionSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ImmediateScrollTouches())
                }
                .onAppear {
                    // A room-focused destination is normally created as the
                    // direct result of a sidebar choice, so its initial jump
                    // still needs an assistive signal. The ordinary whole-
                    // dashboard launch does not need a redundant announcement.
                    scrollToFocusedRoom(proxy: proxy, announcesJump: focusRoom != nil)
                }
                .onChange(of: focusRoom) { _ in
                    scrollToFocusedRoom(proxy: proxy, announcesJump: true)
                }
            }
        }
        .navigationTitle("Home")
        .accessibilityIdentifier("shell.dashboard")
    }

    // Let small rooms share a row, preserving the same grid tracks as a
    // full-width room. Eager section IDs keep sidebar jumps reachable.
    private func sections(width: CGFloat) -> some View {
        let columns = TileGridLayout.columnCount(
            availableWidth: width, orientation: gridOrientation,
            isAccessibilityTextSize: TileGridLayout.isAccessibilityTextSize(sizeCategory)
        )
        let track = TileGridLayout.tileWidth(availableWidth: width, columns: columns)
        let rows = presentation.rowsForDisplay(columns: columns, focusRoom: focusRoom)
        let cameraIDs = Set(presentation.cameraTiles.map(\.id))
        return ForEach(rows, id: \.first?.id) { row in
            HStack(alignment: .top, spacing: Theme.Spacing.tileSpacing) {
                ForEach(row) { section in
                    let span = section.columnSpan(columns)
                    let sectionWidth = track * CGFloat(span) + Theme.Spacing.tileSpacing * CGFloat(span - 1)
                    DeviceSectionView(
                        section: section,
                        availableWidth: sectionWidth + 2 * Theme.Spacing.horizontalScreenMargin,
                        orientation: gridOrientation,
                        actions: actions,
                        opensDetail: opensDetail,
                        ringMediaCoordinator: ringMediaCoordinator,
                        excludingDeviceIDs: cameraIDs
                    )
                    .frame(width: sectionWidth)
                    .id(section.id)
                }
            }
        }
    }

    private func scrollToFocusedRoom(proxy: ScrollViewProxy, announcesJump: Bool) {
        // Let the destination layout materialize first. The scroll is a direct
        // navigation jump, not decorative scroll-jacking or continuous motion.
        let room = presentation.rooms.first { $0.key == focusRoom }
        let targetID = room?.id ?? "shell.dashboard.top"
        DispatchQueue.main.async {
            if DashboardAccessibility.disablesScrollAnimation(reduceMotion: reduceMotion) {
                var transaction = Transaction()
                transaction.animation = nil
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    proxy.scrollTo(targetID, anchor: .top)
                }
            } else {
                proxy.scrollTo(targetID, anchor: .top)
            }

            // A sidebar jump changes context without replacing the dashboard.
            // Announce that context once per target; exact duplicate appear or
            // change callbacks must not turn into repeated speech.
            guard announcesJump, lastAnnouncedScrollTarget != targetID else { return }
            lastAnnouncedScrollTarget = targetID
            UIAccessibility.post(
                notification: .announcement,
                argument: DashboardAccessibility.roomJumpAnnouncement(
                    focusRoom: focusRoom,
                    presentation: presentation
                )
            )
        }
    }
}

/// Useful dedicated favourites surface backed by the same app-local favourite
/// model. It does not imply backend synchronization.
struct FavouritesView: View {
    let presentation: DeviceSectionPresentation
    let gridOrientation: TileGridOrientation
    let actions: ShellActions
    let opensDetail: (DeviceID) -> Void
    let ringMediaCoordinator: RingMediaCoordinator?

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                    Text("Favourites are stored only in this app on this iPad. They do not sync to other devices.")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(Theme.Spacing.tileInternalPadding)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                .fill(Theme.Colors.surface.color)
                        )

                    DeviceSectionView(
                        section: presentation,
                        availableWidth: geometry.size.width,
                        orientation: gridOrientation,
                        actions: actions,
                        opensDetail: opensDetail,
                        ringMediaCoordinator: ringMediaCoordinator
                    )
                }
                .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                .padding(.top, Theme.Spacing.horizontalScreenMargin)
                .padding(.bottom, Theme.Spacing.sectionSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(ImmediateScrollTouches())
            }
            .background(WallpaperBackground())
        }
        .navigationTitle("Favourites")
        .accessibilityIdentifier("shell.favourites")
    }
}
