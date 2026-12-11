import UIKit
import HomeCore
import Security

final class SmokeViewController: UIViewController {
    private let label = UILabel()

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        label.text = "HOMEos backend smoke shell\nStarting HomeCore…"
        label.textAlignment = .center
        label.numberOfLines = 0
        label.font = .preferredFont(forTextStyle: .body)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24)
        ])
        smokeTestHomeCore()
    }

    private func smokeTestHomeCore() {
        Task {
            do {
                let controller = try await HomeController.makeDefault()
                try await controller.start()
                let homeCount = await controller.homes().count

                let credentialKey = CredentialKey(rawValue: "smoke.\(UUID().uuidString)")
                let credentials = KeychainCredentialStore(service: "ai.homeos.smoke")
                try await credentials.setSecret(Data("first".utf8), for: credentialKey)
                let first = try await credentials.secret(for: credentialKey)
                try await credentials.setSecret(Data("second".utf8), for: credentialKey)
                let second = try await credentials.secret(for: credentialKey)
                try await credentials.setSecret(nil, for: credentialKey)
                let deleted = try await credentials.secret(for: credentialKey)
                guard first == Data("first".utf8), second == Data("second".utf8), deleted == nil else {
                    throw NSError(domain: "HOMEosSmoke", code: 1, userInfo: [NSLocalizedDescriptionKey: "Keychain round trip failed"])
                }

                var keyError: Unmanaged<CFError>?
                let attributes: [String: Any] = [
                    kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
                    kSecAttrKeySizeInBits as String: 1024,
                    kSecAttrIsPermanent as String: false
                ]
                guard let privateKey = SecKeyCreateRandomKey(attributes as CFDictionary, &keyError),
                      SecKeyCopyPublicKey(privateKey) != nil else {
                    throw keyError?.takeRetainedValue() ?? NSError(domain: "HOMEosSmoke", code: 2, userInfo: [NSLocalizedDescriptionKey: "Security RSA key generation failed"])
                }

                let message = "HOMEos backend smoke shell\nHomeCore started with \(homeCount) home.\nKeychain and Security checks passed.\nThis is not the product UI."
                print("HOMEOS_SIMULATOR_TEST: PASS")
                fflush(stdout)
                await MainActor.run { label.text = message }
                if CommandLine.arguments.contains("--self-test-and-exit") { exit(0) }
            } catch {
                print("HOMEOS_SIMULATOR_TEST: FAIL \(String(reflecting: error))")
                fflush(stdout)
                await MainActor.run {
                    label.text = "HOMEos backend smoke shell\nSmoke check failed: \(error.localizedDescription)"
                }
                if CommandLine.arguments.contains("--self-test-and-exit") { exit(1) }
            }
        }
    }
}

final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = SmokeViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}

UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
