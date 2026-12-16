import HomeCore
import SwiftUI
import WebRTC

/// Live view and push-to-talk for one Ring camera in its detail sheet. The
/// call starts only when the user taps Start, and ends on Stop, on leaving the
/// detail, or when the app leaves the foreground.
struct RingLiveViewPanel: View {
    let device: Device
    @ObservedObject var coordinator: RingLiveViewCoordinator
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        let state = coordinator.state(for: device.id)
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Label("Live view", systemImage: "video")
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)

            if let peer = coordinator.peer, coordinator.deviceID == device.id, state == .connecting || state == .live {
                RingLiveVideoView(peer: peer)
                    .aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .background(Color.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(connectingOverlay(isConnecting: state == .connecting))
                    .accessibilityLabel(state == .live ? "Live video from \(device.name)" : "Connecting to \(device.name)")
                    .accessibilityIdentifier("ringLive.video")
            }

            Text(statusText(state))
                .font(.footnote)
                .foregroundColor(statusIsFailure(state) ? Theme.StateColors.offlineStale.color : Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ringLive.status")

            HStack(spacing: Theme.Spacing.controlRow) {
                if state == .connecting || state == .live {
                    Button("Stop") { coordinator.stop() }
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("ringLive.stop")
                } else {
                    Button(statusIsFailure(state) ? "Try again" : "Start live view") { coordinator.start(deviceID: device.id) }
                        .buttonStyle(.shellSecondary)
                        .disabled(device.connectivity != .online)
                        .accessibilityIdentifier("ringLive.start")
                }
                if state == .live {
                    talkButton
                }
            }
        }
        .accessibilityElement(children: .contain)
        .onDisappear { if coordinator.deviceID == device.id { coordinator.stop() } }
        .onChange(of: scenePhase) { phase in
            if phase == .background, coordinator.deviceID == device.id { coordinator.stop() }
        }
    }

    private var talkButton: some View {
        Label(coordinator.isTalking ? "Talking…" : "Hold to talk", systemImage: coordinator.isTalking ? "mic.fill" : "mic")
            .font(.body.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Capsule().fill(coordinator.isTalking ? Color.accentColor : Theme.Colors.textSecondary.color.opacity(0.15)))
            .foregroundColor(coordinator.isTalking ? .white : Theme.Colors.textPrimary.color)
            .opacity(coordinator.microphoneDenied ? 0.4 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in coordinator.setTalking(true) }
                    .onEnded { _ in coordinator.setTalking(false) }
            )
            .accessibilityLabel(coordinator.microphoneDenied ? "Talk unavailable, microphone access is off" : "Hold to talk")
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("ringLive.talk")
    }

    @ViewBuilder
    private func connectingOverlay(isConnecting: Bool) -> some View {
        if isConnecting {
            ProgressView("Connecting…")
                .progressViewStyle(.circular)
                .foregroundColor(.white)
        }
    }

    private func statusText(_ state: RingLiveViewState?) -> String {
        switch state {
        case .connecting:
            return "Connecting to the camera through Ring…"
        case .live:
            return coordinator.microphoneDenied
                ? "Live. Talk is off because microphone access is turned off in Settings."
                : "Live. Hold Talk to speak through the camera. Live view stops when you leave this screen."
        case .failed(let reason):
            return reason
        case .ended:
            return "Live view ended."
        case nil:
            return device.connectivity == .online
                ? "Starts a live view through Ring. One camera at a time, only while HOMEos is open."
                : "The camera is offline, so live view isn’t available."
        }
    }

    private func statusIsFailure(_ state: RingLiveViewState?) -> Bool {
        if case .failed = state { return true }
        return false
    }
}

/// Metal-backed WebRTC renderer for the remote video track.
struct RingLiveVideoView: UIViewRepresentable {
    let peer: WebRTCRingPeer

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFit
        peer.attach(view)
        context.coordinator.attached = (peer, view)
        return view
    }

    func updateUIView(_ uiView: RTCMTLVideoView, context: Context) {}

    static func dismantleUIView(_ uiView: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.attached?.0.detach(uiView)
        coordinator.attached = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var attached: (WebRTCRingPeer, RTCMTLVideoView)?
    }
}
