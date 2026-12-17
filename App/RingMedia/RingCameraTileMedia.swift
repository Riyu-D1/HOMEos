import SwiftUI
import HomeAppCore
import HomeCore

/// Real snapshot media inside a camera tile. Until a decoded Ring snapshot is
/// actually available this renders nothing extra; the ordinary tile's existing
/// status line carries concise truthful media state. No grey video rectangle,
/// icon theatre or fake camera frame is substituted.
struct RingCameraTileMediaContent: View {
    let state: RingSnapshotMediaState
    let secondaryTextColor: Color

    @Environment(\.sizeCategory) private var sizeCategory

    var body: some View {
        if let snapshot = state.image {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Image(decorative: snapshot.image, scale: 1.0, orientation: .up)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity, idealHeight: 104, maxHeight: 104)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous))
                    .accessibilityHidden(true)

                snapshotCaption(snapshot: snapshot)
                    .font(.footnote)
                    .foregroundColor(secondaryTextColor)
                    .lineLimit(TileGridLayout.isAccessibilityTextSize(sizeCategory) ? 4 : 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func snapshotCaption(snapshot: RingSnapshotImage) -> some View {
        if state.isLoading {
            Text("Refreshing snapshot…")
        } else if state.failure != nil {
            Text("Refresh failed · may be stale")
        } else {
            Text("Fetched ") + Text(snapshot.fetchedAt, style: .time) + Text(" · capture time unknown · not live")
        }
    }
}

/// Camera-specific tile wrapper. It is the only tile object that observes the
/// narrow media coordinator, so snapshot updates do not invalidate every
/// non-camera tile in the dashboard grid.
struct RingCameraDeviceTileView: View {
    let tile: DeviceTilePresentation
    let actions: ShellActions
    let opensDetail: () -> Void
    @ObservedObject var mediaCoordinator: RingMediaCoordinator

    var body: some View {
        let state = mediaCoordinator.snapshotState(for: tile.device.id)
        DeviceTileView(
            tile: tile,
            actions: actions,
            opensDetail: opensDetail,
            mediaContent: { secondaryTextColor in
                guard state.image != nil else { return nil }
                return AnyView(
                    RingCameraTileMediaContent(
                        state: state,
                        secondaryTextColor: secondaryTextColor
                    )
                )
            },
            mediaAccessibilityValue: RingMediaPresentation.tileAccessibilityValue(
                base: tile.accessibilityValue,
                state: state
            ),
            mediaStateText: tileStateText(state: state)
        )
        .onAppear {
            mediaCoordinator.cameraTileAppeared(device: tile.device, integrationKind: tile.integrationKind)
        }
        .onDisappear {
            mediaCoordinator.cameraTileDisappeared(deviceID: tile.device.id)
        }
    }

    private func tileStateText(state: RingSnapshotMediaState) -> String? {
        // Media status never displaces the tile's higher-priority connectivity,
        // setup, stale-state or pending-command truth. When the device itself is
        // current, the otherwise sparse camera state line may carry concise
        // media demand/failure copy.
        guard tile.availability == .current, !tile.visualState.isPending else { return nil }
        if state.image == nil, state.isLoading {
            return "Checking snapshot…"
        }
        // A dead battery explains the failure better than generic media copy.
        if state.image == nil, state.failure != nil, tile.device.metadata["ring.batteryAlert"] == "lowest" {
            return nil
        }
        if state.image == nil, let failure = state.failure {
            return RingMediaPresentation.tileFailureCopy(failure)
        }
        return nil
    }
}
