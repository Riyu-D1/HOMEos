import AVKit
import Foundation
import HomeAppCore
import HomeCore
import SwiftUI

/// Owns the transient AVPlayer used for one user-requested Ring recording.
/// The signed URL is passed directly into AVFoundation and is never copied
/// into published state, copy, logs or diagnostics. Playback failures are
/// intentionally generic because underlying AVFoundation errors can contain
/// the signed URL.
@MainActor
final class RingRecordingPlaybackModel: ObservableObject {
    @Published private(set) var player: AVPlayer?
    @Published private(set) var failureCopy: String?
    @Published private(set) var requestedPlaybackEventID: String?
    @Published private(set) var playbackEventID: String?

    private var preparationTask: Task<Void, Never>?
    private var preparationRequestID: UUID?
    private var playbackGeneration: UInt64 = 0
    private var statusObservation: NSKeyValueObservation?
    private var failedToEndObserver: NSObjectProtocol?

    var isPreparing: Bool {
        requestedPlaybackEventID != nil
    }

    /// Prepare and play one explicit recording request. The signed URL exists
    /// only inside this playback owner and its direct AVFoundation handoff; the
    /// SwiftUI row never receives it as a value.
    func playRecording(deviceID: DeviceID, eventID: String, coordinator: RingMediaCoordinator) {
        // State-driven button disabling does not make rapid double taps
        // impossible. Treat a repeat tap for the same in-flight/active event as
        // the same user request instead of cancelling and refetching its URL.
        if requestedPlaybackEventID == eventID, preparationTask != nil { return }
        if playbackEventID == eventID { return }

        preparationTask?.cancel()
        preparationTask = nil
        preparationRequestID = nil
        if let requestedPlaybackEventID {
            coordinator.cancelRecordingPreparation(deviceID: deviceID, dingID: requestedPlaybackEventID)
        }
        stop()
        playbackEventID = nil
        requestedPlaybackEventID = eventID

        let requestID = UUID()
        preparationRequestID = requestID
        let recordingTask = coordinator.prepareRecording(deviceID: deviceID, dingID: eventID)
        preparationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let url = try await recordingTask.value
                guard !Task.isCancelled,
                      self.preparationRequestID == requestID,
                      self.requestedPlaybackEventID == eventID else {
                    return
                }
                self.requestedPlaybackEventID = nil
                self.preparationRequestID = nil
                self.playbackEventID = eventID
                self.startPlayer(url: url)
                self.preparationTask = nil
            } catch {
                // A stale task from a replaced row must not clear the newer
                // request's state. Cancellation is similarly intentional and
                // remains free of failure copy.
                guard self.preparationRequestID == requestID else { return }
                if self.requestedPlaybackEventID == eventID {
                    self.requestedPlaybackEventID = nil
                }
                self.preparationRequestID = nil
                self.preparationTask = nil
                // The coordinator owns structured preparation failure state and
                // the row renders that category. The URL/error object is never
                // converted into copy here because it can contain signed media
                // material.
            }
        }
    }

    /// Close a visible player/failure surface. This is not a request to retry;
    /// the next Play button press performs a fresh explicit URL request.
    func closePlayback() {
        stop()
        playbackEventID = nil
    }

    /// Cancel URL preparation and playback together when the row/sheet/scene
    /// loses visibility. Cancellation is deliberately not rendered as failure.
    func cancelPlayback(deviceID: DeviceID, coordinator: RingMediaCoordinator) {
        preparationTask?.cancel()
        preparationTask = nil
        preparationRequestID = nil
        if let requestedPlaybackEventID {
            coordinator.cancelRecordingPreparation(deviceID: deviceID, dingID: requestedPlaybackEventID)
        }
        requestedPlaybackEventID = nil
        closePlayback()
    }

    private func startPlayer(url: URL) {
        stop()
        failureCopy = nil

        let item = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: item)
        playbackGeneration &+= 1
        let generation = playbackGeneration
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            guard observedItem.status == .failed else { return }
            Task { @MainActor in
                self?.playbackDidFail(generation: generation)
            }
        }
        failedToEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.playbackDidFail(generation: generation)
            }
        }

        self.player = player
        player.play()
    }

    private func stop() {
        playbackGeneration &+= 1
        player?.pause()
        player = nil
        statusObservation?.invalidate()
        statusObservation = nil
        if let failedToEndObserver {
            NotificationCenter.default.removeObserver(failedToEndObserver)
        }
        failedToEndObserver = nil
        failureCopy = nil
    }

    private func playbackDidFail(generation: UInt64) {
        guard generation == playbackGeneration, player != nil else { return }
        // Do not leave a broken/black player surface or retain the signed
        // media URL after playback has already failed. The row keeps only
        // generic failure copy; closing then pressing Play is an explicit new
        // URL request.
        player?.pause()
        player = nil
        playbackGeneration &+= 1
        statusObservation?.invalidate()
        statusObservation = nil
        if let failedToEndObserver {
            NotificationCenter.default.removeObserver(failedToEndObserver)
        }
        failedToEndObserver = nil
        failureCopy = RingMediaPresentation.playbackFailureCopy()
    }
}

/// Inline native playback surface. `VideoPlayer` is SwiftUI's AVKit-backed
/// player on iPadOS 15; no web view or custom streaming stack is introduced.
struct RingRecordingPlaybackView: View {
    @ObservedObject var model: RingRecordingPlaybackModel
    let onClose: () -> Void

    var body: some View {
        if model.player != nil || model.failureCopy != nil {
            VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                if let player = model.player {
                    VideoPlayer(player: player)
                        .frame(minHeight: 220, maxHeight: 320)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .continuous))
                        .accessibilityLabel("Ring recording player")
                        .accessibilityIdentifier("ringMedia.player")
                }

                HStack(spacing: Theme.Spacing.controlRow) {
                    Text("Recording playback")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                    Spacer(minLength: Theme.Spacing.controlRow)
                    Button("Close", action: onClose)
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("ringMedia.closePlayer")
                }

                if let failureCopy = model.failureCopy {
                    Text(failureCopy)
                        .font(.footnote)
                        .foregroundColor(Theme.StateColors.warning.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("ringMedia.playbackFailure")
                }
            }
            .accessibilityElement(children: .contain)
        }
    }
}
