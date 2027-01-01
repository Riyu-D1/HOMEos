import SwiftUI
import HomeAppCore
import HomeCore

/// Ring snapshot, delayed cloud-history and recording playback content for the
/// detail sheet. The view observes only the narrow `RingMediaCoordinator`; it
/// never sees adapters, persistence, credentials or signed playback URLs. The
/// playback owner performs the single direct AVFoundation handoff.
struct RingCameraMediaDetailView: View {
    let device: Device
    let integrationKind: IntegrationKind?
    let now: Date
    @ObservedObject var coordinator: RingMediaCoordinator

    @StateObject private var playbackModel = RingRecordingPlaybackModel()

    @Environment(\.sizeCategory) private var sizeCategory
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.ringLiveViewCoordinator) private var liveViewCoordinator

    private var showsLiveView: Bool {
        liveViewCoordinator != nil
            && device.metadata["ring.liveViewDisabled"] != "true"
            && device.metadata["ring.videoEndToEndEncryption"] != "true"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Detail.controlGroupSpacing) {
            if let liveViewCoordinator, showsLiveView {
                RingLiveViewPanel(device: device, coordinator: liveViewCoordinator)
            }
            snapshotSection
            if RingMediaEligibility.supportsEventHistory(device: device, explicitIntegrationKind: integrationKind) {
                historySection
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            coordinator.detailAppeared(device: device, integrationKind: integrationKind)
        }
        .onDisappear {
            playbackModel.cancelPlayback(deviceID: device.id, coordinator: coordinator)
            coordinator.detailDisappeared(deviceID: device.id)
        }
        .onChange(of: scenePhase) { phase in
            guard phase != .active else { return }
            playbackModel.cancelPlayback(deviceID: device.id, coordinator: coordinator)
        }
        .onReceive(NotificationCenter.default.publisher(for: .homeosRingLiveStarted)) { _ in
            // Starting live view must stop any recording playback first.
            playbackModel.cancelPlayback(deviceID: device.id, coordinator: coordinator)
        }
    }

    // MARK: Snapshot

    private var batteryEmpty: Bool {
        device.metadata["ring.batteryEmpty"] == "true" || device.metadata["ring.batteryAlert"] == "lowest"
    }

    private var motionSnapshotsBlocked: Bool {
        device.metadata["ring.snapshotsBlocked"] == "true"
    }

    private var snapshotSection: some View {
        let state = coordinator.snapshotState(for: device.id)
        return VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            sectionHeader(title: "Latest Still", systemImage: "photo")
            Text(RingMediaPresentation.snapshotStillImageCopy)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)

            if batteryEmpty {
                Label("Battery is empty. Charge this camera; Ring won’t capture snapshots or live view until it has power.", systemImage: "battery.0")
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ringMedia.batteryEmpty")
            }
            if motionSnapshotsBlocked {
                Label("Motion detection is off in Ring, so Ring blocks snapshots. Live view is still available.", systemImage: "figure.walk")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ringMedia.motionSnapshotsBlocked")
            }

            if let snapshot = state.image {
                snapshotImage(snapshot)
                snapshotCaption(snapshot: snapshot, state: state)
            } else if state.isLoading {
                mediaStatus("Checking snapshot…")
            } else if let failure = state.failure {
                mediaFailure(RingMediaPresentation.snapshotFailureCopy(failure), identifier: "ringMedia.snapshotFailure")
            } else if RingMediaEligibility.supportsSnapshot(device: device, explicitIntegrationKind: integrationKind) {
                mediaStatus("Snapshot hasn’t been checked yet.")
            } else if !batteryEmpty && !motionSnapshotsBlocked {
                mediaStatus("Snapshot isn’t available for this camera.")
            }

            if RingMediaEligibility.supportsSnapshot(device: device, explicitIntegrationKind: integrationKind) && !batteryEmpty && !motionSnapshotsBlocked {
                Button(state.isLoading ? "Checking snapshot…" : "Refresh snapshot") {
                    coordinator.refreshSnapshot(device: device)
                }
                .buttonStyle(.shellSecondary)
                .disabled(state.isLoading)
                .accessibilityIdentifier("ringMedia.refreshSnapshot")
            }

            if !showsLiveView {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Label(RingMediaPresentation.liveViewUnavailableCopy, systemImage: "video.slash")
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if device.metadata["ring.liveViewDisabled"] == "true" {
                    Text("Ring reports live view is disabled for this camera.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if device.metadata["ring.videoEndToEndEncryption"] == "true" {
                    Text("Ring reports video end-to-end encryption. Live view isn’t available in HOMEos for this camera.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ringMedia.liveViewUnavailable")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ringMedia.snapshotSection")
    }

    private func snapshotImage(_ snapshot: RingSnapshotImage) -> some View {
        Image(snapshot.image, scale: 1.0, orientation: .up, label: Text("Latest Ring snapshot. Still image, not live view."))
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(maxWidth: .infinity, maxHeight: 320)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel("Latest Ring snapshot fetched by HOMEos. Capture time not reported. Still image, not live view.")
            .accessibilityIdentifier("ringMedia.snapshotImage")
    }

    @ViewBuilder
    private func snapshotCaption(snapshot: RingSnapshotImage, state: RingSnapshotMediaState) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
            if state.isLoading {
                mediaStatus("Refreshing snapshot… The visible image is an earlier still.")
            } else if state.failure != nil {
                mediaStatus("Refresh failed · showing an earlier snapshot that may be stale.")
            } else {
                (Text("Fetched by HOMEos at ") + Text(snapshot.fetchedAt, style: .time) + Text(" · \(RingMediaPresentation.snapshotAgeCopy(age: coordinator.snapshotAge(for: device.id))) · capture time not reported · still image, not live"))
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let failure = state.failure, !state.isLoading {
                mediaFailure(RingMediaPresentation.snapshotFailureCopy(failure), identifier: "ringMedia.snapshotRefreshFailure")
            }
        }
    }

    // MARK: Delayed cloud history and recording playback

    private var historySection: some View {
        let state = coordinator.historyState(for: device.id)
        let rows = RingMediaPresentation.historyRows(events: state.history?.events ?? [], device: device, now: now)
        return VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            sectionHeader(title: "Recent Activity", systemImage: "clock")
            Text(RingMediaPresentation.cloudHistoryDelayCopy)
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            if RingMediaEligibility.cameraCapability(for: device)?.supportsRecordingHistory == true {
                Text(RingMediaPresentation.recordingUncertaintyCopy)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if device.metadata["ring.videoEndToEndEncryption"] == "true" {
                    Text("Ring reports video end-to-end encryption. Encrypted recordings can’t be played in HOMEos; older unencrypted recordings may remain available.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ringMedia.recordingEncryptionNotice")
                }
            }

            if state.isLoading {
                mediaStatus(state.history == nil ? "Checking Ring history…" : "Refreshing Ring history…")
            }
            if let failure = state.failure, !state.isLoading {
                let prefix = state.history == nil ? "" : "Refresh failed. "
                mediaFailure(prefix + RingMediaPresentation.historyFailureCopy(failure), identifier: "ringMedia.historyFailure")
            }

            if let history = state.history {
                if rows.isEmpty {
                    mediaStatus("No recent \(RingMediaPresentation.historySubjectCopy(device: device)) were reported.")
                } else {
                    VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
                        ForEach(rows) { row in
                            historyRow(row)
                        }
                    }
                }
                (Text("Checked ") + Text(history.fetchedAt, style: .time) + Text(" · delayed cloud history"))
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(state.isLoading ? "Checking history…" : "Refresh history") {
                coordinator.refreshHistory(device: device)
            }
            .buttonStyle(.shellSecondary)
            .disabled(state.isLoading)
            .accessibilityIdentifier("ringMedia.refreshHistory")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ringMedia.historySection")
    }

    private func historyRow(_ row: RingEventHistoryRowPresentation) -> some View {
        let preparation = coordinator.recordingPreparationState(for: row.eventID)
        return VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            if sizeCategory.isAccessibilityCategory {
                historyRowMainContent(row)
                if row.canPreparePlayback, playbackModel.playbackEventID != row.eventID {
                    playbackButton(row: row, preparation: preparation)
                }
            } else {
                HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
                    historyRowMainContent(row)
                    Spacer(minLength: Theme.Spacing.controlRow)
                    if row.canPreparePlayback, playbackModel.playbackEventID != row.eventID {
                        playbackButton(row: row, preparation: preparation)
                    }
                }
            }

            if let failure = preparation.failure {
                mediaFailure(RingMediaPresentation.recordingFailureCopy(failure), identifier: "ringMedia.recordingFailure.\(row.eventID)")
            }
            if playbackModel.playbackEventID == row.eventID {
                RingRecordingPlaybackView(model: playbackModel) {
                    playbackModel.closePlayback()
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ringMedia.event.\(row.eventID)")
    }

    private func historyRowMainContent(_ row: RingEventHistoryRowPresentation) -> some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: row.kind == "ding" ? "bell.fill" : "figure.walk")
                .font(.title3)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent / 2) {
                Text(row.title)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text(row.occurrenceCopy)
                    .font(.footnote)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text(row.recordingCopy)
                    .font(.footnote)
                    .foregroundColor(recordingCopyColor(row.recordingAvailability).color)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func playbackButton(
        row: RingEventHistoryRowPresentation,
        preparation: RingRecordingPreparationState
    ) -> some View {
        Button(preparation.isLoading ? "Preparing…" : (preparation.failure == nil ? "Play recording" : "Try again")) {
            playRecording(row)
        }
        .buttonStyle(.shellSecondary)
        .disabled(preparation.isLoading || playbackModel.isPreparing)
        .accessibilityIdentifier("ringMedia.playRecording.\(row.eventID)")
    }

    private func playRecording(_ row: RingEventHistoryRowPresentation) {
        // Stop live view before recording playback begins: the A8 decodes one
        // video stream at a time and two audio sessions would fight.
        if let live = liveViewCoordinator, live.deviceID != nil {
            live.stop()
        }
        playbackModel.playRecording(deviceID: device.id, eventID: row.eventID, coordinator: coordinator)
    }

    // MARK: Shared presentation primitives

    private func sectionHeader(title: String, systemImage: String) -> some View {
        HStack(spacing: Theme.Spacing.headerToContent) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .accessibilityHidden(true)
            Text(title)
                .font(.title3)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
    }

    private func mediaStatus(_ copy: String) -> some View {
        Text(copy)
            .font(.footnote)
            .foregroundColor(Theme.Colors.textSecondary.color)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func mediaFailure(_ copy: String, identifier: String) -> some View {
        Text(copy)
            .font(.footnote)
            .foregroundColor(Theme.StateColors.warning.color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier(identifier)
    }

    private func recordingCopyColor(_ availability: RingRecordingAvailability) -> DynamicColorValue {
        switch availability {
        case .processing, .unknown:
            return Theme.StateColors.warning
        case .unsupported, .unavailable:
            return Theme.StateColors.offlineStale
        case .ready:
            return Theme.Colors.textSecondary
        }
    }
}

/// Explicit sample-mode media truthfulness. Sample data deliberately contains
/// no fake JPEG/MP4 assets, so the camera remains an ordinary truthful sample
/// device rather than pretending to have media.
struct RingSampleCameraMediaNotice: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Label("Ring media in sample data", systemImage: "photo")
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            Text("Sample camera data is read-only. Snapshots, Ring cloud history and recordings are not fetched in sample mode, and no fake media is shown.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text("The live-view controls above are the real screen. Start does not contact Ring in sample mode.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("ringMedia.sampleNotice")
    }
}

/// Sample-mode live-view stage. It uses the same panel as a signed-in camera.
/// The sample ticket source fails closed, so Start never opens a Ring socket.
struct RingSampleLiveStage: View {
    let device: Device
    @Environment(\.ringLiveViewCoordinator) private var coordinator

    var body: some View {
        if let coordinator {
            RingLiveViewPanel(device: device, coordinator: coordinator)
        }
    }
}
