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
    @Published private(set) var peer: WebRTCRingPeer?

    private let tickets: any RingLiveTicketSource
    private var session: RingLiveViewSession?
    private var generation = 0
    private var backgroundObserver: NSObjectProtocol?
    private var statsTask: Task<Void, Never>?
    private var liveStartedAt: Date?

    init(tickets: any RingLiveTicketSource) {
        self.tickets = tickets
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func state(for deviceID: DeviceID) -> RingLiveViewState? {
        self.deviceID == deviceID ? state : nil
    }

    func start(deviceID: DeviceID) {
        let previous = session
        generation += 1
        let token = generation
        self.deviceID = deviceID
        state = .connecting
        hasPicture = false
        liveStartedAt = nil
        isTalking = false
        peer = nil
        session = nil
        statsTask?.cancel()
        statsTask = nil
        Task { @MainActor in
            if let previous { await previous.stop() }
            guard token == generation else { return }
            configureAudioSession(active: false)
            await requestMicrophoneAccessIfNeeded()
            guard token == generation else { return }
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

    func stop() {
        generation += 1
        let token = generation
        let stopping = session
        if state == .connecting || state == .live { state = .ended }
        Task { @MainActor in
            await tearDown(session: stopping, token: token)
        }
    }

    func setTalking(_ talking: Bool) {
        guard state == .live, !microphoneDenied, isTalking != talking, let session else { return }
        isTalking = talking
        Task { await session.setTalking(talking) }
    }

    private func startStatsLogging() {
        statsTask?.cancel()
        statsTask = Task { @MainActor [weak self] in
            var ticks = 0
            while !Task.isCancelled {
                guard let self else { return }
                let delivered = self.peer?.deliveredFrameCount() ?? 0
                if delivered > 0 {
                    if !self.hasPicture {
                        self.peer?.rebindRenderers()
                    }
                    self.hasPicture = true
                } else if self.state == .live, let started = self.liveStartedAt, Date().timeIntervalSince(started) >= 8 {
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
                if ticks % 10 == 0 {
                    self.peer?.logInboundVideoStats()
                }
                ticks += 1
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    private func tearDown(session: RingLiveViewSession?, token: Int) async {
        if let session { await session.stop() }
        guard token == generation else { return }
        statsTask?.cancel()
        statsTask = nil
        self.session = nil
        peer = nil
        isTalking = false
        hasPicture = false
        liveStartedAt = nil
        configureAudioSession(active: false)
    }

    private func requestMicrophoneAccessIfNeeded() async {
        let audioSession = AVAudioSession.sharedInstance()
        switch audioSession.recordPermission {
        case .granted:
            microphoneDenied = false
        case .denied:
            microphoneDenied = true
        default:
            let granted = await withCheckedContinuation { continuation in
                audioSession.requestRecordPermission { continuation.resume(returning: $0) }
            }
            microphoneDenied = !granted
        }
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
