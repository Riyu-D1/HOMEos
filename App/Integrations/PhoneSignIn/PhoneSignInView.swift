import SwiftUI

/// iPad side of "Sign in with phone": the QR code, the link, who is
/// connecting and the result.
struct PhoneSignInView: View {
    @ObservedObject var controller: PhoneSignInController
    let integrationName: String
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.Spacing.sectionSpacing) {
                Text("Sign in to \(integrationName) with your phone")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(Theme.Colors.textPrimary.color)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Scan the code with a phone on the same Wi-Fi network. The link works once and expires in 5 minutes.")
                    .font(.callout)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)

                if let qrImage = controller.qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .padding(12)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityLabel("QR code for the phone sign-in link")
                        .accessibilityIdentifier("phoneSignIn.qr")
                }
                if let url = controller.url {
                    Text(url.absoluteString)
                        .font(.footnote.monospaced())
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("phoneSignIn.url")
                }

                HStack(spacing: Theme.Spacing.controlRow) {
                    if showsProgress { ProgressView() }
                    Text(statusText)
                        .font(.body)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("phoneSignIn.status")

                Button(controller.isListening ? "Cancel" : "Done") {
                    if controller.isListening { controller.cancel() }
                    onClose()
                }
                .buttonStyle(.integrationAction(controller.isListening ? .secondary : .primary))
                .accessibilityIdentifier("phoneSignIn.close")
            }
            .padding(Theme.Spacing.horizontalScreenMargin)
            .background(ImmediateScrollTouches())
        }
        .background(WallpaperBackground())
        .accessibilityIdentifier("phoneSignIn")
    }

    private var showsProgress: Bool {
        switch controller.status {
        case .starting, .signingIn: return true
        default: return false
        }
    }

    private var statusText: String {
        switch controller.status {
        case .idle, .starting:
            return "Starting…"
        case .waiting:
            return "Waiting for your phone…"
        case .phoneOpened(let from):
            return "Phone at \(from) opened the sign-in page."
        case .signingIn(let from):
            return "Phone at \(from) connected. Signing in…"
        case .needsCode(let from):
            return "Phone at \(from): enter the verification code on the phone."
        case .finished(let success, let message):
            let client = controller.lastClient.map { " (phone at \($0))" } ?? ""
            return success ? "Signed in\(client). \(message)" : "Sign-in didn’t complete\(client). \(message)"
        case .stopped(let reason):
            return reason
        }
    }
}
