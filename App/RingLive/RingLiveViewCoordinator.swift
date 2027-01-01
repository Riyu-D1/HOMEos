import AVFoundation
import HomeAppCore
import HomeCore
import SwiftUI
import UIKit
import WebRTC

/// Feature flag for Ring live view. On by default; set the user default
/// `homeos.feature.ringLiveView` to false (or launch with
/// `--disable-ring-live-view`) to fall back to the snapshot-only surface.
enum RingLiveViewFeature {
    static let defaultsKey = "homeos.feature.ringLiveView"

    static var isEnabled: Bool {
        if CommandLine.arguments.contains("--disable-ring-live-view") { return false }
        return UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true
    }
}

/// Ticket lookup for one live view. Production uses the Ring adapter through
/// `HomeControllerRingMediaBackend`. Sample UI uses a source that fails closed
/// and never opens a socket.
protocol RingLiveTicketSource: Sendable {
    func liveViewTicket(deviceID: DeviceID) async throws -> RingLiveViewTicket
}

extension HomeControllerRingMediaBackend: RingLiveTicketSource {}

struct SampleRingLiveTicketSource: RingLiveTicketSource {
    func liveViewTicket(deviceID: DeviceID) async throws -> RingLiveViewTicket {
        throw HomeCoreError.unsupported("Sample UI does not contact Ring.")
    }
}

/// App-wide owner of at most one foreground Ring live-view call. Starting a
/// camera ends any other call first (one stream at a time on the 2 GB A8),
/// and entering the background tears the call down.
@MainActor
final class RingLiveViewCoordinator: ObservableObject {
    @Published private(set) var deviceID: DeviceID?
    @Published private(set) var state: RingLiveViewState?
    @Published private(set) var isTalking = false
    @Published private(set) var microphoneDenied = false
    @Published private(set) var hasPicture = false
    /// True when the picture arrived earlier but frames have stopped flowing
    /// within the bounded recovery window.
    @Published private(set) var isReconnecting = false
    @Published private(set) var peer: WebRTCRingPeer?

    private let tickets: any RingLiveTicketSource
    /// Set by the app after construction so the single media coordinator can
    /// pause its snapshot scheduler during a live view.
    weak var mediaCoordinator: RingMediaCoordinator?
    private var session: RingLiveViewSession?
    private var generation = 0
    private var backgroundObserver: NSObjectProtocol?
    private var sceneObserver: NSObjectProtocol?
    private var ambientObserver: NSObjectProtocol?
    private var audioObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    private var statsTask: Task<Void, Never>?
    private var liveStartedAt: Date?
    private var lastDeliveredFrameAt: Date?
    private var teardownTask: Task<Void, Never>?

    /// Talk press/release generation. Every press and release bumps it; an
    /// async press that resumes with an outdated generation disables the mic.
    private var talkGeneration = 0
    private enum MicrophoneAuthorization {
        case unknown
        case granted
        case denied
    }
    private var microphoneAuthorization: MicrophoneAuthorization = .unknown
    private var microphoneRequestTask: Task<Bool, Never>?

    /// Frozen-picture recovery: show reconnecting after 4 seconds without a
    /// new frame, give up after 12 seconds.
    private static let frozenFrameReconnectSeconds: TimeInterval = 4
    private static let frozenFrameTimeoutSeconds: TimeInterval = 12

    init(tickets: any RingLiveTicketSource) {
        self.tickets = tickets
        let center = NotificationCenter.default
        backgroundObserver = center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        // Scene inactivity (Control Center, app switcher, lock) must silence
        // Talk immediately, even before the app reaches the background state.
        sceneObserver = center.addObserver(forName: UIScene.willDeactivateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        // Ambient kiosk entry must explicitly end the stream and silence mic.
        ambientObserver = center.addObserver(forName: .homeosRingLiveStopRequested, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        // Audio-session interruptions and route changes are handled in one
        // place so no view has to guess whether the microphone is still live.
        audioObserver = center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in self?.stop() }
        }
        routeObserver = center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor in self?.stop() }
        }
    }

    deinit {
        let center = NotificationCenter.default
        if let backgroundObserver { center.removeObserver(backgroundObserver) }
        if let sceneObserver { center.removeObserver(sceneObserver) }
        if let ambientObserver { center.removeObserver(ambientObserver) }
        if let audioObserver { center.removeObserver(audioObserver) }
        if let routeObserver { center.removeObserver(routeObserver) }
    }

    func state(for deviceID: DeviceID) -> RingLiveViewState? {
        self.deviceID == deviceID ? state : nil
    }

    func start(deviceID: DeviceID) {
        let previous = session
        generation += 1
        let token = generation
        talkGeneration &+= 1
        self.deviceID = deviceID
        mediaCoordinator?.setLiveViewDevice(deviceID)
        NotificationCenter.default.post(name: .homeosRingLiveStarted, object: nil)
        state = .connecting
        hasPicture = false
        isReconnecting = false
        liveStartedAt = nil
        lastDeliveredFrameAt = nil
        isTalking = false
        peer = nil
        session = nil
        statsTask?.cancel()
        statsTask = nil
        Task { @MainActor in
            if let previous { await previous.stop() }
            guard token == generation else { return }
            configureAudioSession(active: false)
            // Microphone permission is requested only when Talk is first
            // pressed; watching live video needs no microphone access.
            do {
                let ticket = try await tickets.liveViewTicket(deviceID: deviceID)
                guard token == generation else { return }
                guard let request = RingLiveSignalling.webSocketRequest(ticket: ticket.ticket) else {
                    state = .failed("Couldn’t reach Ring to start the live view.")
                    return
                }
                configureAudioSession(active: true)
                let peer = WebRTCRingPeer()
                let session = RingLiveViewSession(
                    doorbotID: ticket.doorbotID,
                    socket: URLSessionRingSignallingSocket(request: request),
                    peer: peer
                ) { [weak self] newState in
                    Task { @MainActor in
                        guard let self, token == self.generation else { return }
                        self.state = newState
                        if newState == .live {
                            self.liveStartedAt = Date()
                            self.startStatsLogging()
                        }
                        if newState != .live {
                            self.isReconnecting = false
                        }
                        if newState != .connecting && newState != .live {
                            await self.tearDown(session: self.session, token: token)
                        }
                    }
                }
                peer.setHandlers(
                    localCandidate: { candidate, index in Task { await session.localCandidate(candidate, mLineIndex: index) } },
                    connection: { event in Task { await session.peerEvent(event) } }
                )
                self.peer = peer
                self.session = session
                await session.start()
            } catch {
                RingDiagnostics.log.info("live ticket failed: \(RingDiagnostics.describe(error), privacy: .public)")
                guard token == generation else { return }
                state = .failed("Couldn’t reach Ring to start the live view.")
            }
        }
    }

    /// Ends the call. The mic is silenced synchronously and every concurrent
    /// caller awaits the same bounded teardown task.
    func stop() {
        generation += 1
        let token = generation
        talkGeneration &+= 1
        isTalking = false
        isReconnecting = false
        let stopping = session
        if let stopping {
            Task { await stopping.cancelTalking() }
        }
        mediaCoordinator?.setLiveViewDevice(nil)
        if state == .connecting || state == .live { state = .ended }
        let prior = teardownTask
        let task = Task { @MainActor [weak self] in
            if let prior { await prior.value }
            await self?.tearDown(session: stopping, token: token)
        }
        teardownTask = task
    }

    /// Every press/release bumps `talkGeneration`. Release disables the mic at
    /// once. A press requests microphone permission on first use, and enables
    /// the mic only if this press is still the newest one and the call is live
    /// after each await.
    func setTalking(_ talking: Bool) {
        talkGeneration &+= 1
        let press = talkGeneration
        guard let session else {
            isTalking = false
            return
        }
        guard talking else {
            isTalking = false
            Task { await session.cancelTalking() }
            return
        }
        guard state == .live, !microphoneDenied, !isTalking else { return }
        isTalking = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            let authorized = await self.ensureMicrophoneAuthorized()
            guard press == self.talkGeneration, self.state == .live, self.isTalking else {
                await session.cancelTalking()
                return
            }
            guard authorized else {
                self.microphoneDenied = true
                self.isTalking = false
                await session.cancelTalking()
                return
            }
            await session.setTalking(true)
            guard press == self.talkGeneration, self.state == .live, self.isTalking else {
                await session.cancelTalking()
                return
            }
        }
    }

    private func startStatsLogging() {
        statsTask?.cancel()
        statsTask = Task { @MainActor [weak self] in
            var ticks = 0
            var lastCount = 0
            while !Task.isCancelled {
                guard let self else { return }
                let delivered = self.peer?.deliveredFrameCount() ?? 0
                let now = Date()
                if delivered > 0 {
                    if !self.hasPicture {
                        self.peer?.rebindRenderers()
                        self.hasPicture = true
                    }
                    if delivered != lastCount {
                        lastCount = delivered
                        self.lastDeliveredFrameAt = now
                        if self.isReconnecting { self.isReconnecting = false }
                    }
                } else if self.state == .live, let started = self.liveStartedAt, now.timeIntervalSince(started) >= 8 {
                    self.peer?.rebindRenderers()
                    if (self.peer?.deliveredFrameCount() ?? 0) == 0 {
                        let stopping = self.session
                        self.generation += 1
                        let token = self.generation
                        self.state = .failed("The camera connected but no picture arrived.")
                        await self.tearDown(session: stopping, token: token)
                        return
                    }
                }
                // Frozen picture after the first frame: surface reconnecting,
                // nudge the renderers, and fail within a bounded window.
                if self.state == .live, self.hasPicture, let lastFrame = self.lastDeliveredFrameAt {
                    let frozenFor = now.timeIntervalSince(lastFrame)
                    if frozenFor >= Self.frozenFrameReconnectSeconds, !self.isReconnecting {
                        self.isReconnecting = true
                        self.peer?.rebindRenderers()
                    }
                    if frozenFor >= Self.frozenFrameTimeoutSeconds {
                        let stopping = self.session
                        self.generation += 1
                        let token = self.generation
                        self.isReconnecting = false
                        self.state = .failed("The live picture stopped arriving. Try starting the live view again.")
                        await self.tearDown(session: stopping, token: token)
                        return
                    }
                }
                if ticks % 10 == 0 {
                    self.peer?.logInboundVideoStats()
                }
                ticks += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func tearDown(session: RingLiveViewSession?, token: Int) async {
        talkGeneration &+= 1
        isTalking = false
        if let session {
            await session.cancelTalking()
            await session.stop()
        }
        guard token == generation else { return }
        statsTask?.cancel()
        statsTask = nil
        self.session = nil
        peer = nil
        isReconnecting = false
        hasPicture = false
        liveStartedAt = nil
        lastDeliveredFrameAt = nil
        mediaCoordinator?.setLiveViewDevice(nil)
        configureAudioSession(active: false)
    }

    /// Requests microphone access the first time Talk is pressed. Concurrent
    /// presses share one prompt.
    private func ensureMicrophoneAuthorized() async -> Bool {
        let audioSession = AVAudioSession.sharedInstance()
        if microphoneAuthorization == .unknown {
            switch audioSession.recordPermission {
            case .granted:
                microphoneAuthorization = .granted
            case .denied:
                microphoneAuthorization = .denied
            default:
                break
            }
        }
        switch microphoneAuthorization {
        case .granted:
            microphoneDenied = false
            return true
        case .denied:
            microphoneDenied = true
            return false
        case .unknown:
            break
        }
        let task: Task<Bool, Never>
        if let existing = microphoneRequestTask {
            task = existing
        } else {
            task = Task {
                await withCheckedContinuation { continuation in
                    audioSession.requestRecordPermission { granted in
                        continuation.resume(returning: granted)
                    }
                }
            }
            microphoneRequestTask = task
        }
        let granted = await task.value
        microphoneRequestTask = nil
        microphoneAuthorization = granted ? .granted : .denied
        microphoneDenied = !granted
        return granted
    }

    private func configureAudioSession(active: Bool) {
        let audioSession = RTCAudioSession.sharedInstance()
        audioSession.lockForConfiguration()
        defer { audioSession.unlockForConfiguration() }
        if active {
            try? audioSession.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker, .allowBluetoothHFP])
        }
        try? audioSession.setActive(active)
    }
}

/// Lets detail views find the app's live-view coordinator without threading
/// it through every shell view. Absent in sample mode.
private struct RingLiveViewCoordinatorKey: EnvironmentKey {
    static let defaultValue: RingLiveViewCoordinator? = nil
}

extension EnvironmentValues {
    var ringLiveViewCoordinator: RingLiveViewCoordinator? {
        get { self[RingLiveViewCoordinatorKey.self] }
        set { self[RingLiveViewCoordinatorKey.self] = newValue }
    }
}
