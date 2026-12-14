import SwiftUI
import HomeAppCore
import HomeCore

/// Vertically scrolling Home dashboard. Room sidebar selections keep this full
/// dashboard in place and move the scroll position to the requested room
/// section rather than replacing it with a room-only mental model.
struct DashboardView: View {
    let presentation: DashboardPresentation
    let focusRoom: RoomGroupKey?
    let actions: ShellActions
    let opensDetail: (DeviceID) -> Void

    var body: some View {
        GeometryReader { geometry in
            let orientation: TileGridOrientation = geometry.size.width < geometry.size.height ? .portrait : .landscape
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                        Color.clear
                            .frame(height: 0)
                            .id("shell.dashboard.top")

                        if let sampleNotice = presentation.sampleNotice {
                            HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                                Image(systemName: SymbolCatalog.status.information.activeName)
                                    .foregroundColor(Theme.StateColors.warning.color)
                                    .accessibilityHidden(true)
                                Text(sampleNotice)
                                    .font(.callout)
                                    .foregroundColor(Theme.Colors.textPrimary.color)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(Theme.Spacing.tileInternalPadding)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                    .fill(Theme.Colors.surface.color)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous)
                                    .strokeBorder(Theme.StateColors.warning.color, lineWidth: Theme.Border.hairlineWidth)
                            )
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("shell.dashboard.sampleNotice")
                        }

                        SummaryCapsulesView(
                            capsules: presentation.capsules,
                            availableWidth: geometry.size.width
                        )

                        DeviceSectionView(
                            section: presentation.favourites,
                            availableWidth: geometry.size.width,
                            orientation: orientation,
                            actions: actions,
                            opensDetail: opensDetail
                        )
                        .id("shell.section.favourites")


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

                        ForEach(presentation.rooms) { section in
                            DeviceSectionView(
                                section: section,
                                availableWidth: geometry.size.width,
                                orientation: orientation,
                                actions: actions,
                                opensDetail: opensDetail
                            )
                            .id(section.explicitID)
                        }


                    }
                    .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                    .padding(.top, Theme.Spacing.horizontalScreenMargin)
                    .padding(.bottom, ShellLayout.askBarReservedBottomInset + Theme.Spacing.sectionSpacing)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
                .onAppear {
                    scrollToFocusedRoom(proxy: proxy)
                }
                .onChange(of: focusRoom) { _ in
                    scrollToFocusedRoom(proxy: proxy)
                }
            }
        }
        .navigationTitle("Home")
        .accessibilityIdentifier("shell.dashboard")
    }

    private func scrollToFocusedRoom(proxy: ScrollViewProxy) {
        // Let the destination layout materialize first. The scroll is a direct
        // navigation jump, not decorative scroll-jacking or continuous motion.
        DispatchQueue.main.async {
            if let focusRoom {
                proxy.scrollTo(ShellPresentationFactory.sectionID(for: focusRoom), anchor: .top)
            } else {
                proxy.scrollTo("shell.dashboard.top", anchor: .top)
            }
        }
    }
}

/// Useful dedicated favourites surface backed by the same app-local favourite
/// model. It does not imply backend synchronization.
struct FavouritesView: View {
    let presentation: DeviceSectionPresentation
    let actions: ShellActions
    let opensDetail: (DeviceID) -> Void

    var body: some View {
        GeometryReader { geometry in
            let orientation: TileGridOrientation = geometry.size.width < geometry.size.height ? .portrait : .landscape
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                    Text("Favourites are stored only in this app on this iPad. They do not sync to other devices.")
                        .font(.callout)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)

                    DeviceSectionView(
                        section: presentation,
                        availableWidth: geometry.size.width,
                        orientation: orientation,
                        actions: actions,
                        opensDetail: opensDetail
                    )
                }
                .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                .padding(.top, Theme.Spacing.horizontalScreenMargin)
                .padding(.bottom, ShellLayout.askBarReservedBottomInset + Theme.Spacing.sectionSpacing)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.Wallpaper.linearGradient.ignoresSafeArea())
        }
        .navigationTitle("Favourites")
        .accessibilityIdentifier("shell.favourites")
    }
}
