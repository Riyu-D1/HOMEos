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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastAnnouncedScrollTarget: String?

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                        SummaryCapsulesView(
                            capsules: presentation.capsules,
                            availableWidth: geometry.size.width
                        )
                        .id("shell.dashboard.top")

                        DeviceSectionView(
                            section: presentation.favourites,
                            availableWidth: geometry.size.width,
                            orientation: gridOrientation,
                            actions: actions,
                            opensDetail: opensDetail,
                            ringMediaCoordinator: ringMediaCoordinator
                        )
                        .id("shell.section.favourites")

                        ForEach(presentation.rooms) { section in
                            DeviceSectionView(
                                section: section,
                                availableWidth: geometry.size.width,
                                orientation: gridOrientation,
                                actions: actions,
                                opensDetail: opensDetail,
                                ringMediaCoordinator: ringMediaCoordinator
                            )
                            .id(section.explicitID)
                        }

                        if let emptyText = presentation.emptyText {
                            Text(emptyText)
                                .font(.body)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(Theme.Detail.outerPadding)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                        .fill(Theme.Colors.surface.color)
                                )
                                .accessibilityIdentifier("shell.dashboard.empty")
                        }

                        if let sampleNotice = presentation.sampleNotice {
                            Text(sampleNotice)
                                .font(.footnote)
                                .foregroundColor(Theme.Colors.textSecondary.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("shell.dashboard.sampleNotice")
                        }
                    }
                    .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                    .padding(.top, Theme.Spacing.horizontalScreenMargin)
                    .padding(.bottom, Theme.Spacing.sectionSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.bottom, AskHomeBarMetrics.fallbackReservedBottomInset)
                .background(WallpaperBackground())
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

    private func scrollToFocusedRoom(proxy: ScrollViewProxy, announcesJump: Bool) {
        // Let the destination layout materialize first. The scroll is a direct
        // navigation jump, not decorative scroll-jacking or continuous motion.
        let targetID = focusRoom.map(ShellPresentationFactory.sectionID(for:)) ?? "shell.dashboard.top"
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
            }
            .background(WallpaperBackground())
        }
        .navigationTitle("Favourites")
        .accessibilityIdentifier("shell.favourites")
    }
}
