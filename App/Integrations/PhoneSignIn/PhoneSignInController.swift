import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import UIKit

/// Runs one "Sign in with phone" attempt for the active integration sign-in.
/// The phone only supplies the same email/password/code inputs the iPad form
/// would; the existing coordinator and reducer perform the sign-in, and the
/// secrets go into the same in-memory secret store and then Keychain.
@MainActor
final class PhoneSignInController: ObservableObject {
    enum Status: Equatable {
        case idle
        case starting
        case waiting
        case phoneOpened(from: String)
        case signingIn(from: String)
        case needsCode(from: String)
        case finished(success: Bool, message: String)
        case stopped(String)
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var url: URL?
    @Published private(set) var qrImage: UIImage?
    @Published private(set) var lastClient: String?

    private let makeListener: () -> PhoneSignInListening
    private let localAddress: () -> String?
    private let lifetime: TimeInterval
    private let now: () -> Date
    private var listener: PhoneSignInListening?
    private var session: PhoneSignInSession?
    private var timeoutTask: Task<Void, Never>?
    private var backgroundObserver: NSObjectProtocol?
    private weak var coordinator: IntegrationSettingsCoordinator?

    init(
        makeListener: @escaping () -> PhoneSignInListening = { NWPhoneSignInListener() },
        localAddress: @escaping () -> String? = { NWPhoneSignInListener.localIPv4Address() },
        lifetime: TimeInterval = PhoneSignInSession.lifetime,
        now: @escaping () -> Date = Date.init
    ) {
        self.makeListener = makeListener
        self.localAddress = localAddress
        self.lifetime = lifetime
        self.now = now
    }

    var isActive: Bool {
        switch status {
        case .idle: return false
        default: return true
        }
    }

    var isListening: Bool { listener != nil }

    func start(coordinator: IntegrationSettingsCoordinator) async {
        guard listener == nil else { return }
        self.coordinator = coordinator
        status = .starting
        guard let address = localAddress() else {
            status = .stopped("Connect this iPad to Wi-Fi to sign in with a phone.")
            return
        }
        let session = PhoneSignInSession(now: now(), lifetime: lifetime)
        let listener = makeListener()
        self.session = session
        self.listener = listener
        do {
            let port = try await listener.start { [weak self] request, remote in
                await self?.handle(request, remote: remote) ?? PhoneSignInPage.message(status: 404, title: "Not found", text: "Not found.")
            }
            guard self.listener === listener else { return }
            let url = URL(string: "http://\(address):\(port)/\(session.token)")
            self.url = url
            qrImage = url.flatMap { Self.qrCode(for: $0.absoluteString) }
            status = .waiting
        } catch {
            stop(reason: "The phone sign-in link couldn’t be started.")
            return
        }
        backgroundObserver = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop(reason: "Phone sign-in stopped because HOMEos left the screen.") }
        }
        let lifetime = self.lifetime
        timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(lifetime * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stop(reason: "The phone sign-in link expired. Start again to get a new code.")
        }
    }

    /// Stops listening; the token can never be used again.
    func stop(reason: String) {
        session?.close()
        listener?.stop()
        listener = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        if let backgroundObserver { NotificationCenter.default.removeObserver(backgroundObserver) }
        backgroundObserver = nil
        url = nil
        qrImage = nil
        if case .finished = status { return }
        status = .stopped(reason)
    }

    func cancel() {
        stop(reason: "Phone sign-in cancelled.")
    }

    func reset() {
        stop(reason: "")
        status = .idle
        lastClient = nil
    }

    func handle(_ request: PhoneSignInHTTPRequest, remote: String) async -> Data {
        guard var session = self.session else {
            return PhoneSignInPage.message(status: 404, title: "Not found", text: "Not found.")
        }
        let decision = session.authorize(method: request.method, path: request.path, now: now())
        self.session = session
        switch decision {
        case .notFound:
            return PhoneSignInPage.message(status: 404, title: "Not found", text: "Not found.")
        case .expired:
            stop(reason: "The phone sign-in link expired. Start again to get a new code.")
            return PhoneSignInPage.message(status: 410, title: "Link expired", text: "Scan a new code on the iPad.")
        case .alreadyUsed:
            return PhoneSignInPage.message(status: 410, title: "Link already used", text: "Check the iPad, or scan a new code there.")
        case .allowed(let route):
            lastClient = remote
            return await perform(route, request: request, remote: remote)
        }
    }

    private func perform(_ route: PhoneSignInSession.Route, request: PhoneSignInHTTPRequest, remote: String) async -> Data {
        guard let coordinator, let flow = coordinator.activeAuthentication, let token = session?.token else {
            stop(reason: "The sign-in on the iPad was closed.")
            return PhoneSignInPage.message(title: "Sign-in closed", text: "The sign-in on the iPad was closed.")
        }
        switch route {
        case .form:
            if case .waiting = status { status = .phoneOpened(from: remote) }
            return PhoneSignInPage.credentialsForm(token: token, integrationName: flow.integrationName)
        case .submitCredentials:
            status = .signingIn(from: remote)
            coordinator.updateAuthenticationUsername(request.form["email"] ?? "")
            coordinator.authenticationSecretBinding(for: .password).wrappedValue = request.form["password"] ?? ""
            await coordinator.submitAuthenticationCredentials()
        case .submitCode:
            status = .signingIn(from: remote)
            coordinator.authenticationSecretBinding(for: .oneTimeCode).wrappedValue = request.form["code"] ?? ""
            await coordinator.submitOneTimeCode()
        }
        return outcomePage(coordinator: coordinator, token: token, remote: remote)
    }

    private func outcomePage(coordinator: IntegrationSettingsCoordinator, token: String, remote: String) -> Data {
        guard let flow = coordinator.activeAuthentication else {
            stop(reason: "The sign-in on the iPad was closed.")
            return PhoneSignInPage.message(title: "Sign-in closed", text: "The sign-in on the iPad was closed.")
        }
        switch flow.phase {
        case .needsOneTimeCode(let prompt):
            session?.markAwaitingCode()
            status = .needsCode(from: remote)
            return PhoneSignInPage.codeForm(token: token, prompt: prompt)
        case .authenticated:
            status = .finished(success: true, message: flow.statusCopy)
            stop(reason: "")
            return PhoneSignInPage.message(title: "Signed in", text: "\(flow.integrationName) is signed in on the iPad. You can close this page.")
        default:
            status = .finished(success: false, message: flow.statusCopy)
            stop(reason: "")
            return PhoneSignInPage.message(title: "Sign-in didn’t complete", text: flow.statusCopy)
        }
    }

    static func qrCode(for text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
