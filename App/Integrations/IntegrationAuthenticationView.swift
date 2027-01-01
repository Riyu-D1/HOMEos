import HomeCore
import SwiftUI

/// Reusable interactive authentication surface. The one-time-code field is
/// shown only after the backend continuation asks for it; the view never
/// hard-codes a provider-specific password/2FA sequence.
struct IntegrationAuthenticationView: View {
    let state: IntegrationAuthenticationFlowState
    let username: Binding<String>
    let password: Binding<String>
    let oneTimeCode: Binding<String>
    let refreshToken: Binding<String>
    let canSubmitCredentials: Bool
    let canSubmitOneTimeCode: Bool
    let onSelectMethod: (IntegrationAuthenticationMethod) -> Void
    let onSubmitCredentials: () -> Void
    let onSubmitOneTimeCode: () -> Void
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onDone: () -> Void
    let onSignInWithPhone: (() -> Void)?

    /// Keyboard-driven focus so an owner on a hardware keyboard can move
    /// through the fields, keep the submit action reachable with the keyboard
    /// open, and never lose a typed value to a dismissed keyboard.
    private enum Field: Hashable {
        case username
        case password
        case oneTimeCode
    }

    @FocusState private var focusedField: Field?

    init(
        state: IntegrationAuthenticationFlowState,
        username: Binding<String>,
        password: Binding<String>,
        oneTimeCode: Binding<String>,
        refreshToken: Binding<String>,
        canSubmitCredentials: Bool,
        canSubmitOneTimeCode: Bool,
        onSelectMethod: @escaping (IntegrationAuthenticationMethod) -> Void = { _ in },
        onSubmitCredentials: @escaping () -> Void = {},
        onSubmitOneTimeCode: @escaping () -> Void = {},
        onCancel: @escaping () -> Void = {},
        onRetry: @escaping () -> Void = {},
        onDone: @escaping () -> Void = {},
        onSignInWithPhone: (() -> Void)? = nil
    ) {
        self.state = state
        self.username = username
        self.password = password
        self.oneTimeCode = oneTimeCode
        self.refreshToken = refreshToken
        self.canSubmitCredentials = canSubmitCredentials
        self.canSubmitOneTimeCode = canSubmitOneTimeCode
        self.onSelectMethod = onSelectMethod
        self.onSubmitCredentials = onSubmitCredentials
        self.onSubmitOneTimeCode = onSubmitOneTimeCode
        self.onCancel = onCancel
        self.onRetry = onRetry
        self.onDone = onDone
        self.onSignInWithPhone = onSignInWithPhone
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.tileSpacing) {
                    header
                    statusPanel
                    if showsInputControls {
                        inputPanel
                    }
                    actionsPanel
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                .padding(.vertical, Theme.Spacing.horizontalScreenMargin)
                .background(ImmediateScrollTouches())
            }
            .onChange(of: focusedField) { field in
                // Keep the focused field visible above the keyboard rather than
                // hidden under the keyboard inset or below the fold.
                guard let field else { return }
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo(field, anchor: .center)
                }
            }
        }
        .background(WallpaperBackground())
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer(minLength: 0)
                if focusedField == .username {
                    Button("Next") {
                        if state.phase.acceptsCredentialSubmission && state.method == .usernamePassword {
                            focusedField = .password
                        }
                    }
                    .accessibilityIdentifier("integrations.authentication.next")
                }
                Button(primaryCredentialActionTitle) {
                    submitFromKeyboard()
                }
                .disabled(!keyboardSubmitEnabled)
                .accessibilityIdentifier("integrations.authentication.keyboardSubmit")
                Button("Done") {
                    focusedField = nil
                }
                .accessibilityIdentifier("integrations.authentication.keyboardDone")
            }
        }
        .accessibilityIdentifier("integrations.authentication.\(state.integrationID.rawValue)")
    }

    private var keyboardSubmitEnabled: Bool {
        if state.phase.acceptsCredentialSubmission { return canSubmitCredentials }
        if state.phase.acceptsOneTimeCodeSubmission { return canSubmitOneTimeCode }
        return false
    }

    private func submitFromKeyboard() {
        if state.phase.acceptsCredentialSubmission {
            onSubmitCredentials()
        } else if state.phase.acceptsOneTimeCodeSubmission {
            onSubmitOneTimeCode()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Sign in to \(state.integrationName)")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .fixedSize(horizontal: false, vertical: true)
            Text("HOMEos keeps your sign-in details in Keychain on this iPad.")
                .font(.callout)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusPanel: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.controlRow) {
            Image(systemName: statusSymbolName)
                .font(.title2)
                .foregroundColor(statusSymbolColor)
                .frame(width: Theme.HitTarget.minimum, height: Theme.HitTarget.minimum)
                .background(Circle().fill(statusSymbolColor.opacity(0.1)))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle)
                    .font(.headline)
                    .foregroundColor(Theme.Colors.textPrimary.color)
                Text(state.statusCopy)
                    .font(.body)
                    .foregroundColor(Theme.Colors.textSecondary.color)
                    .fixedSize(horizontal: false, vertical: true)
                if isAuthenticating {
                    ProgressView()
                        .progressViewStyle(.circular)
                    Text("You can cancel while HOMEos checks these details.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(statusTitle). \(state.statusCopy)")
        .accessibilityIdentifier("integrations.authentication.status")
    }

    private var inputPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if showsMethodPicker {
                AuthenticationMethodChooser(
                    state: state,
                    onSelectMethod: onSelectMethod
                )
            }

            if state.phase.acceptsCredentialSubmission {
                switch state.method {
                case .usernamePassword:
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                        Text("Username")
                            .font(.headline)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                        TextField("Email address", text: username)
                            .textContentType(.username)
                            .keyboardType(.emailAddress)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .signInField()
                            .focused($focusedField, equals: .username)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .password }
                            .id(Field.username)
                            .disabled(isAuthenticating)
                            .accessibilityLabel("\(state.integrationName) username")
                            .accessibilityIdentifier("integrations.authentication.username")
                    }
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                        Text("Password")
                            .font(.headline)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                        SecureField("Enter password", text: password)
                            .textContentType(.password)
                            .signInField()
                            .focused($focusedField, equals: .password)
                            .submitLabel(.done)
                            .onSubmit {
                                if canSubmitCredentials { onSubmitCredentials() }
                            }
                            .id(Field.password)
                            .disabled(isAuthenticating)
                            .accessibilityLabel("\(state.integrationName) password")
                            .accessibilityIdentifier("integrations.authentication.password")
                    }
                case .refreshToken:
                    VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                        Text("Refresh token")
                            .font(.headline)
                            .foregroundColor(Theme.Colors.textPrimary.color)
                        SecureField("Refresh token", text: refreshToken)
                            .textContentType(.password)
                            .signInField()
                            .disabled(isAuthenticating)
                            .accessibilityLabel("Ring refresh token")
                            .accessibilityIdentifier("integrations.authentication.refreshToken")
                        Text("Paste a current token. Keep it private like a password.")
                            .font(.footnote)
                            .foregroundColor(Theme.Colors.textSecondary.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            if state.phase.acceptsOneTimeCodeSubmission {
                VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
                    Text("Verification code")
                        .font(.headline)
                        .foregroundColor(Theme.Colors.textPrimary.color)
                    SecureField("Verification code", text: oneTimeCode)
                        .textContentType(.oneTimeCode)
                        .signInField()
                        .focused($focusedField, equals: .oneTimeCode)
                        .submitLabel(.done)
                        .onSubmit {
                            if canSubmitOneTimeCode { onSubmitOneTimeCode() }
                        }
                        .id(Field.oneTimeCode)
                        .accessibilityLabel("\(state.integrationName) verification code")
                        .accessibilityIdentifier("integrations.authentication.oneTimeCode")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Theme.Spacing.horizontalScreenMargin)
        .integrationPanel()
    }

    private var actionsPanel: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.controlRow) {
            if state.phase.acceptsCredentialSubmission {
                Button(primaryCredentialActionTitle) {
                    onSubmitCredentials()
                }
                .buttonStyle(.integrationAction(.primary))
                .disabled(!canSubmitCredentials)
                .accessibilityIdentifier("integrations.authentication.submitCredentials")
                if !canSubmitCredentials {
                    Text(state.method == .usernamePassword ? "Enter your email and password to sign in." : "Paste a refresh token to continue.")
                        .font(.footnote)
                        .foregroundColor(Theme.Colors.textSecondary.color)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("integrations.authentication.submitHint")
                }
                if let onSignInWithPhone, state.method == .usernamePassword {
                    Button(action: onSignInWithPhone) {
                        Label("Sign in with phone", systemImage: "qrcode")
                    }
                    .buttonStyle(.integrationAction(.secondary))
                    .accessibilityHint("Shows a QR code to type your details on a phone on the same Wi-Fi")
                    .accessibilityIdentifier("integrations.authentication.signInWithPhone")
                }
            }

            if state.phase.acceptsOneTimeCodeSubmission {
                Button("Verify code") {
                    onSubmitOneTimeCode()
                }
                .buttonStyle(.integrationAction(.primary))
                .disabled(!canSubmitOneTimeCode)
                .accessibilityIdentifier("integrations.authentication.submitOneTimeCode")
            }

            if isFailed {
                Button("Try again") {
                    onRetry()
                }
                .buttonStyle(.integrationAction(.primary))
                .accessibilityIdentifier("integrations.authentication.tryAgain")
            }

            if isTerminal {
                Button("Done") {
                    onDone()
                }
                .buttonStyle(.integrationAction(isFailed ? .secondary : .primary))
                .accessibilityIdentifier("integrations.authentication.done")
            } else {
                Button("Cancel") {
                    onCancel()
                }
                .buttonStyle(.integrationAction(.secondary))
                .accessibilityIdentifier("integrations.authentication.cancel")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var primaryCredentialActionTitle: String {
        switch state.method {
        case .usernamePassword:
            return "Sign in"
        case .refreshToken:
            return "Continue"
        }
    }

    private var showsInputControls: Bool {
        showsMethodPicker || state.phase.acceptsCredentialSubmission || state.phase.acceptsOneTimeCodeSubmission
    }

    private var showsMethodPicker: Bool {
        guard state.supportedMethods.count > 1 else { return false }
        switch state.phase {
        case .credentialEntry, .needsPassword:
            return true
        case .idle, .authenticating, .needsOneTimeCode, .authenticated, .failed, .cancelled:
            return false
        }
    }

    private var isAuthenticating: Bool {
        if case .authenticating = state.phase { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = state.phase { return true }
        return false
    }

    private var isTerminal: Bool {
        switch state.phase {
        case .authenticated, .failed, .cancelled:
            return true
        case .idle, .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode:
            return false
        }
    }

    private var statusTitle: String {
        switch state.phase {
        case .authenticating:
            return "Signing in"
        case .authenticated:
            return "Signed in"
        case .failed:
            return "Sign-in didn't complete"
        case .cancelled:
            return "Cancelled"
        case .needsOneTimeCode:
            return "Verification required"
        case .needsPassword:
            return "More information required"
        case .idle, .credentialEntry:
            return "Sign-in details"
        }
    }

    private var statusSymbolName: String {
        switch state.phase {
        case .authenticated:
            return SymbolCatalog.status.readySuccess.activeName
        case .failed:
            return SymbolCatalog.status.warningDegraded.activeName
        case .cancelled:
            return SymbolCatalog.status.criticalUnsupported.activeName
        case .idle, .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode:
            return SymbolCatalog.status.authenticationRequired.activeName
        }
    }

    private var statusSymbolColor: Color {
        switch state.phase {
        case .authenticated:
            return Theme.StateColors.success.color
        case .failed:
            return Theme.StateColors.warning.color
        case .cancelled:
            return Theme.StateColors.offlineStale.color
        case .idle, .credentialEntry, .authenticating, .needsPassword, .needsOneTimeCode:
            return Theme.Colors.textSecondary.color
        }
    }
}

/// Coordinator-backed authentication content for a later shell. Keeping this
/// adapter inside the integrations feature prevents every shell presenter from
/// duplicating the secure bindings, task hopping and cancellation-sensitive
/// dismissal callbacks, while still leaving sheet/navigation placement to the
/// shell.
@MainActor
struct IntegrationAuthenticationCoordinatorView: View {
    @ObservedObject var coordinator: IntegrationSettingsCoordinator
    @StateObject private var phoneSignIn = PhoneSignInController()

    var body: some View {
        Group {
            if let state = coordinator.activeAuthentication, phoneSignIn.isActive {
                PhoneSignInView(controller: phoneSignIn, integrationName: state.integrationName) {
                    phoneSignIn.reset()
                }
            } else if let state = coordinator.activeAuthentication {
                IntegrationAuthenticationView(
                    state: state,
                    username: coordinator.authenticationUsernameBinding,
                    password: coordinator.authenticationSecretBinding(for: .password),
                    oneTimeCode: coordinator.authenticationSecretBinding(for: .oneTimeCode),
                    refreshToken: coordinator.authenticationSecretBinding(for: .refreshToken),
                    canSubmitCredentials: coordinator.canSubmitAuthenticationCredentials,
                    canSubmitOneTimeCode: coordinator.canSubmitOneTimeCode,
                    onSelectMethod: { method in
                        coordinator.selectAuthenticationMethod(method)
                    },
                    onSubmitCredentials: {
                        Task {
                            await coordinator.submitAuthenticationCredentials()
                        }
                    },
                    onSubmitOneTimeCode: {
                        Task {
                            await coordinator.submitOneTimeCode()
                        }
                    },
                    onCancel: {
                        coordinator.dismissAuthentication()
                    },
                    onRetry: {
                        coordinator.retryAuthentication()
                    },
                    onDone: {
                        coordinator.dismissAuthentication()
                    },
                    onSignInWithPhone: {
                        Task { await phoneSignIn.start(coordinator: coordinator) }
                    }
                )
            }
        }
        .onDisappear { phoneSignIn.reset() }
        .onChange(of: phoneSignIn.status) { status in
            if case .finished(success: true, message: _) = status {
                phoneSignIn.reset()
                coordinator.dismissAuthentication()
            }
        }
    }
}

/// Vertical large-type-safe method choices. Unlike a segmented control, these
/// real buttons can wrap and grow across the full Dynamic Type range while
/// exposing an explicit selected accessibility trait.
private struct AuthenticationMethodChooser: View {
    let state: IntegrationAuthenticationFlowState
    let onSelectMethod: (IntegrationAuthenticationMethod) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.headerToContent) {
            Text("Sign-in method")
                .font(.headline)
                .foregroundColor(Theme.Colors.textPrimary.color)
                .accessibilityAddTraits(.isHeader)
            ForEach(state.supportedMethods, id: \.self) { method in
                Button {
                    onSelectMethod(method)
                } label: {
                    HStack(spacing: Theme.Spacing.headerToContent) {
                        Image(systemName: method == state.method ? "checkmark.circle.fill" : "circle")
                            .accessibilityHidden(true)
                        Text(method.title)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: Theme.Spacing.headerToContent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.integrationAction(.secondary))
                .accessibilityAddTraits(method == state.method ? .isSelected : [])
                .accessibilityLabel("\(method.title), sign-in method")
                .accessibilityIdentifier("integrations.authentication.method.\(method.rawValue)")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct SignInFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .padding(.horizontal, Theme.Spacing.tileInternalPadding)
            .frame(minHeight: Theme.HitTarget.minimum, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .fill(Theme.Colors.tileOffFallback.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.button, style: .continuous)
                    .strokeBorder(Theme.Colors.separator.color, lineWidth: Theme.Border.hairlineWidth)
            )
    }
}

private extension View {
    func signInField() -> some View {
        modifier(SignInFieldModifier())
    }
}

/// Read-only sign-in appearance for visual review. Submitting does nothing and
/// contacts no service.
struct SampleSignInPreview: View {
    @State private var username = ""
    @State private var password = ""
    @State private var oneTimeCode = ""
    @State private var refreshToken = ""

    private var state: IntegrationAuthenticationFlowState {
        IntegrationAuthenticationFlowState(
            integrationID: IntegrationID(rawValue: "sample.hive"),
            integrationName: "Hive",
            kind: .hive,
            phase: .credentialEntry(prompt: nil)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            Text("Sample preview. Nothing is sent to Hive.")
                .font(.footnote)
                .foregroundColor(Theme.Colors.textSecondary.color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(maxWidth: 560)
                .padding(.horizontal, Theme.Spacing.horizontalScreenMargin)
                .padding(.top, Theme.Spacing.horizontalScreenMargin)
                .accessibilityIdentifier("sample.signInPreview.notice")
            IntegrationAuthenticationView(
                state: state,
                username: $username,
                password: $password,
                oneTimeCode: $oneTimeCode,
                refreshToken: $refreshToken,
                canSubmitCredentials: !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !password.isEmpty,
                canSubmitOneTimeCode: false,
                onSignInWithPhone: {}
            )
        }
        .background(WallpaperBackground())
        .accessibilityIdentifier("sample.signInPreview")
    }
}
