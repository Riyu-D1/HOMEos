import AVFoundation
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
    @State private var isExpanded = false

    /// Ring refuses video while the battery is empty; do not offer a Start
    /// that is guaranteed to fail.
    private var batteryEmpty: Bool {
        device.metadata["ring.batteryEmpty"] == "true" || device.metadata["ring.batteryAlert"] == "lowest"
    }

    var body: some View {
        let state = coordinator.state(for: device.id)
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Label("Live view", systemImage: "video")
                .font(.title3.weight(.semibold))
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)

            // Keep Start / Stop / Talk above the 16:9 stage so the primary
            // action stays on screen in the 1024×768 landscape sheet.
            HStack(spacing: Theme.Spacing.controlRow) {
                if state == .connecting || state == .live {
                    Button("Stop") { coordinator.stop() }
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("ringLive.stop")
                } else {
                    Button(statusIsFailure(state) ? "Try again" : "Start live view") { coordinator.start(deviceID: device.id) }
                        .buttonStyle(.shellSecondary)
                        .disabled(device.connectivity != .online || batteryEmpty)
                        .accessibilityIdentifier("ringLive.start")
                }
                if state == .live {
                    talkButton
                }
                if (state == .live || state == .connecting), coordinator.peer != nil, coordinator.deviceID == device.id {
                    Button("Expand") { isExpanded = true }
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("ringLive.expand")
                }
            }
            if batteryEmpty {
                Label("Battery is empty. Charge the camera before using live view.", systemImage: "battery.0")
                    .font(.footnote)
                    .foregroundColor(Theme.StateColors.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("ringLive.batteryEmpty")
            }

            Text(statusText(state))
                .font(.footnote)
                .foregroundColor(statusIsFailure(state) ? Theme.StateColors.offlineStale.color : Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("ringLive.status")

            videoStage(state: state)
                .accessibilityIdentifier("ringLive.video")
        }
        .accessibilityElement(children: .contain)
        .fullScreenCover(isPresented: $isExpanded) {
            RingExpandedLiveView(device: device, coordinator: coordinator) {
                isExpanded = false
            }
        }
        .onChange(of: state) { newState in
            if newState != .live && newState != .connecting { isExpanded = false }
        }
        .onDisappear {
            isExpanded = false
            if coordinator.deviceID == device.id { coordinator.stop() }
        }
        .onChange(of: scenePhase) { phase in
            if phase != .active, coordinator.deviceID == device.id { coordinator.stop() }
        }
        .onChange(of: device.connectivity) { connectivity in
            if connectivity != .online, coordinator.deviceID == device.id { coordinator.stop() }
        }
    }

    private var talkButton: some View {
        Label(coordinator.isTalking ? "Talking…" : "Hold to talk", systemImage: coordinator.isTalking ? "mic.fill" : "mic")
            .font(.body.weight(.semibold))
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(Capsule().fill(coordinator.isTalking ? Color.accentColor : Theme.Colors.textSecondary.color.opacity(0.15)))
            // Active Talk uses dark text on the mint accent: white-on-mint
            // measured 1.93:1 contrast, which is unreadable on the panel.
            .foregroundColor(Theme.Colors.textPrimary.color)
            .opacity(coordinator.microphoneDenied ? 0.4 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in coordinator.setTalking(true) }
                    .onEnded { _ in coordinator.setTalking(false) }
            )
            .accessibilityLabel(coordinator.microphoneDenied ? "Talk unavailable, microphone access is off" : "Hold to talk")
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Press and hold to speak through the camera")
            .accessibilityIdentifier("ringLive.talk")
            .accessibilityAction {
                coordinator.setTalking(!coordinator.isTalking)
            }
    }

    /// The picture area is always present so the sheet has a stable stage.
    /// Before Start it says it has not started; it never pretends a still
    /// rectangle is a live picture. SwiftUI masks are not applied to the
    /// WebRTC view: a `clipShape` composites Metal to black.
    @ViewBuilder
    private func videoStage(state: RingLiveViewState?) -> some View {
        let showsStream = coordinator.peer != nil && coordinator.deviceID == device.id && (state == .connecting || state == .live)
        if showsStream, let peer = coordinator.peer {
            ZStack {
                RingLiveVideoView(peer: peer)
                if state == .connecting {
                    ProgressView("Connecting…")
                        .progressViewStyle(.circular)
                        .foregroundColor(.white)
                } else if state == .live, coordinator.isReconnecting {
                    Text("Reconnecting…")
                        .font(.callout)
                        .foregroundColor(.white)
                } else if state == .live, !coordinator.hasPicture {
                    Text("Waiting for picture…")
                        .font(.callout)
                        .foregroundColor(.white)
                }
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 220)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(stageAccessibilityLabel(state))
        } else {
            ZStack {
                Color.black
                Text(idleStageTitle(state))
                    .font(.callout)
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .padding(Theme.Spacing.tileInternalPadding)
            }
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .frame(maxHeight: 220)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(stageAccessibilityLabel(state))
        }
    }

    private func idleStageTitle(_ state: RingLiveViewState?) -> String {
        switch state {
        case .ended:
            return "Live view ended"
        case .failed:
            return "Live view didn’t start"
        case .connecting:
            return "Connecting…"
        case .live:
            return "Waiting for picture…"
        case nil:
            if let active = coordinator.deviceID, active != device.id, coordinator.state == .connecting || coordinator.state == .live {
                return "Another camera is live"
            }
            return device.connectivity == .online ? "Not started" : "Camera offline"
        }
    }

    private func stageAccessibilityLabel(_ state: RingLiveViewState?) -> String {
        switch state {
        case .live:
            return coordinator.hasPicture
                ? "Live video from \(device.name)"
                : "Connected to \(device.name), waiting for picture"
        case .connecting:
            return "Connecting to \(device.name)"
        case .ended:
            return "Live view ended"
        case .failed:
            return "Live view didn’t start"
        case nil:
            return device.connectivity == .online
                ? "Live view has not started"
                : "The camera is offline, so live view isn’t available"
        }
    }

    private func statusText(_ state: RingLiveViewState?) -> String {
        switch state {
        case .connecting:
            return "Connecting to the camera through Ring…"
        case .live:
            if !coordinator.hasPicture {
                return "Connected. Waiting for the camera picture…"
            }
            if coordinator.isReconnecting {
                return "The picture paused. Reconnecting to the camera…"
            }
            return coordinator.microphoneDenied
                ? "Live. Talk is off because microphone access is turned off in Settings."
                : "Live. Hold Talk to speak through the camera. Live view stops when you leave this screen."
        case .failed(let reason):
            return reason
        case .ended:
            return "Live view ended."
        case nil:
            if let active = coordinator.deviceID, active != device.id, coordinator.state == .connecting || coordinator.state == .live {
                return "Another camera is using live view. Stop that call before starting this one."
            }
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

/// Native expanded viewing mode for the active Ring call. It uses the same
/// single WebRTC peer and stops with the coordinator, so expanding never
/// opens a second stream on the 2 GB A8.
private struct RingExpandedLiveView: View {
    let device: Device
    @ObservedObject var coordinator: RingLiveViewCoordinator
    let dismiss: () -> Void

    var body: some View {
        let state = coordinator.state(for: device.id)
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: Theme.Spacing.controlRow) {
                HStack(spacing: Theme.Spacing.controlRow) {
                    Text(device.name)
                        .font(.headline)
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Done", action: dismiss)
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("ringLive.expanded.done")
                }
                Spacer(minLength: 0)
                if let peer = coordinator.peer, coordinator.deviceID == device.id,
                   state == .live || state == .connecting {
                    RingLiveVideoView(peer: peer)
                        .aspectRatio(16.0 / 9.0, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Expanded live video from \(device.name)")
                        .accessibilityIdentifier("ringLive.expanded.video")
                } else {
                    Text("Live view isn’t running.")
                        .foregroundColor(.white)
                        .accessibilityIdentifier("ringLive.expanded.idle")
                }
                Spacer(minLength: 0)
                HStack(spacing: Theme.Spacing.controlRow) {
                    Button("Stop") { coordinator.stop() }
                        .buttonStyle(.shellSecondary)
                        .accessibilityIdentifier("ringLive.expanded.stop")
                    if state == .live {
                        Label(coordinator.isTalking ? "Talking…" : "Hold to talk", systemImage: coordinator.isTalking ? "mic.fill" : "mic")
                            .font(.body.weight(.semibold))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(Capsule().fill(coordinator.isTalking ? Color.accentColor : Color.white.opacity(0.15)))
                            .foregroundColor(coordinator.isTalking ? Theme.Colors.textPrimary.color : .white)
                            .gesture(
                                DragGesture(minimumDistance: 0)
                                    .onChanged { _ in coordinator.setTalking(true) }
                                    .onEnded { _ in coordinator.setTalking(false) }
                            )
                            .accessibilityLabel(coordinator.microphoneDenied ? "Talk unavailable, microphone access is off" : "Hold to talk")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("ringLive.expanded.talk")
                    }
                }
            }
            .padding(Theme.Detail.outerPadding)
        }
    }
}

/// Remote Ring picture. The simulator uses an `AVSampleBufferDisplayLayer`
/// because `RTCMTLVideoView` stays black there even after frames decode.
/// The device keeps the Metal renderer, which is the cheap path on an A8.
/// Neither path is masked by SwiftUI: Metal draws outside the layer tree
/// SwiftUI samples, so `clipShape` shows a black rectangle.
struct RingLiveVideoView: UIViewRepresentable {
    let peer: WebRTCRingPeer

    func makeUIView(context: Context) -> RingVideoContainerView {
        let view = RingVideoContainerView()
        peer.attach(view.renderer)
        context.coordinator.attached = (peer, view.renderer)
        return view
    }

    func updateUIView(_ uiView: RingVideoContainerView, context: Context) {
        if context.coordinator.attached?.0 !== peer || context.coordinator.attached?.1 !== uiView.renderer {
            context.coordinator.attached?.0.detach(context.coordinator.attached?.1 ?? uiView.renderer)
            peer.attach(uiView.renderer)
            context.coordinator.attached = (peer, uiView.renderer)
        }
    }

    static func dismantleUIView(_ uiView: RingVideoContainerView, coordinator: Coordinator) {
        if let attached = coordinator.attached {
            attached.0.detach(attached.1)
        }
        coordinator.attached = nil
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var attached: (WebRTCRingPeer, RTCVideoRenderer)?
    }
}

final class RingVideoContainerView: UIView {
    let renderer: RTCVideoRenderer
    private let picture: UIView

    override init(frame: CGRect) {
        #if targetEnvironment(simulator)
        let sample = RingSampleBufferVideoView(frame: .zero)
        picture = sample
        renderer = sample
        #else
        let metal = RTCMTLVideoView(frame: .zero)
        metal.videoContentMode = .scaleAspectFit
        metal.backgroundColor = .black
        picture = metal
        renderer = metal
        #endif
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        picture.translatesAutoresizingMaskIntoConstraints = false
        addSubview(picture)
        NSLayoutConstraint.activate([
            picture.leadingAnchor.constraint(equalTo: leadingAnchor),
            picture.trailingAnchor.constraint(equalTo: trailingAnchor),
            picture.topAnchor.constraint(equalTo: topAnchor),
            picture.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }
}

#if targetEnvironment(simulator)
/// Displays decoded `CVPixelBuffer` frames. WebRTC's H.264 decoder emits those
/// buffers; this layer shows them on the simulator, where the Metal view does not.
final class RingSampleBufferVideoView: UIView, RTCVideoRenderer {
    private let displayLayer = AVSampleBufferDisplayLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        displayLayer.videoGravity = .resizeAspect
        displayLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        displayLayer.frame = bounds
    }

    func setSize(_ size: CGSize) {}

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame, let pixelBuffer = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer else { return }
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            formatDescriptionOut: &format
        ) == noErr, let format else { return }
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(value: frame.timeStampNs, timescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: kCFAllocatorDefault,
            imageBuffer: pixelBuffer,
            dataReady: true,
            makeDataReadyCallback: nil,
            refcon: nil,
            formatDescription: format,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        ) == noErr, let sample else { return }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true) as? [NSMutableDictionary],
           let first = attachments.first {
            first[kCMSampleAttachmentKey_DisplayImmediately as NSString] = true
        }
        let rotation = frame.rotation
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.displayLayer.status == .failed {
                self.displayLayer.flush()
            }
            self.displayLayer.setAffineTransform(Self.transform(for: rotation))
            if self.displayLayer.isReadyForMoreMediaData {
                self.displayLayer.enqueue(sample)
            }
        }
    }

    private static func transform(for rotation: RTCVideoRotation) -> CGAffineTransform {
        switch rotation {
        case ._90:
            return CGAffineTransform(rotationAngle: .pi / 2)
        case ._180:
            return CGAffineTransform(rotationAngle: .pi)
        case ._270:
            return CGAffineTransform(rotationAngle: -.pi / 2)
        default:
            return .identity
        }
    }
}
#endif
