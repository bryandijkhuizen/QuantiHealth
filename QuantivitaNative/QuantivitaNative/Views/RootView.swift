import AuthenticationServices
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("accentColor") private var accentColor = "violet"

    var body: some View {
        Group {
            switch model.stage {
            case .authentication: AuthView()
            case .permissions: HealthPermissionView()
            case .dashboard: RDAppShell()
            }
        }
        .tint(QuantivitaAppearance.color(accentColor))
        .whatsNewSheet(appName: "Quantivita", isEligible: model.stage == .dashboard, isReturningUser: model.launchedWithSavedAccount)
        .sheet(isPresented: $model.offerAccountMerge) { AccountMergeSheet() }
        .alert("Quantivita", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) { Button("OK") { model.message = nil } } message: { Text(model.message ?? "") }
    }
}

private struct AuthView: View {
    @EnvironmentObject private var model: AppModel
    @State private var appleNonce = AppleNonce.random()

    var body: some View {
        ZStack {
            RDColor.background.ignoresSafeArea()
            VStack(spacing: 24) {
                Spacer()
                VStack(spacing: 18) {
                    Image(systemName: "waveform.path.ecg.rectangle.fill")
                        .font(.system(size: 60))
                        .foregroundStyle(.tint)
                    Text("Quantivita")
                        .font(.system(size: 36, weight: .bold))
                    Text("Recovery, sleep and training in one private health companion.")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                VStack(spacing: 12) {
                    SignInWithAppleButton(.continue) { request in
                        request.requestedScopes = []
                        appleNonce = AppleNonce.random()
                        request.nonce = AppleNonce.sha256(appleNonce)
                    } onCompletion: { result in
                        switch result {
                        case let .success(authorization):
                            guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential else { return }
                            let nonce = appleNonce
                            Task {
                                await model.signInWithApple(
                                    userIdentifier: apple.user, identityToken: apple.identityToken, nonce: nonce
                                )
                            }
                        case let .failure(error):
                            if (error as? ASAuthorizationError)?.code != .canceled {
                                model.message = error.localizedDescription
                            }
                        }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    .disabled(model.isLoading)

                    Button { Task { await model.continueOffline() } } label: {
                        Label("Continue offline", systemImage: "icloud.slash")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .frame(height: 54)
                    }
                    .buttonStyle(.bordered)
                    .foregroundStyle(.primary)
                    .clipShape(RoundedRectangle(cornerRadius: RDRadius.control, style: .continuous))
                    .disabled(model.isLoading)
                    .opacity(model.isLoading ? 0.55 : 1)
                }
                .frame(maxWidth: .infinity)

                if model.isLoading {
                    ProgressView()
                }
            }
            .padding(28)
        }
    }
}

private struct HealthPermissionView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Image(systemName: "heart.text.square.fill").font(.system(size: 60)).foregroundStyle(RDColor.health)
            Text("Connect Apple Health").font(.largeTitle.bold())
            Text("Quantivita reads only the health categories needed for recovery, sleep and workout insights. You control every permission in Apple Health.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary)
            Spacer()
            Button { Task { await model.authorizeHealth() } } label: {
                if model.isLoading { ProgressView().frame(maxWidth: .infinity) }
                else { Text("Review Health permissions").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .padding(28).background(RDColor.background.ignoresSafeArea())
    }
}

/// Hard link (docs/progressa-integration.md §10.8): offered once, right after a first Apple
/// sign-in created a new shared account, for people who use Progressa with email/password.
private struct AccountMergeSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var email = ""
    @State private var password = ""
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Quantivita and Progressa now share one account. If you already use Progressa with an email address and password, sign in with it here so both apps use that account.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Section("Progressa account") {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                Section {
                    Button {
                        Task { error = await model.mergeIntoProgressaAccount(email: email, password: password) }
                    } label: {
                        if model.isLoading { ProgressView() } else { Text("Use my Progressa account") }
                    }
                    .disabled(model.isLoading || email.isEmpty || password.isEmpty)
                } footer: {
                    Text("Your Apple ID is added to that account. Nothing in Progressa is removed.")
                }
            }
            .navigationTitle("Already use Progressa?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Not now") { dismiss() }.disabled(model.isLoading)
                }
            }
        }
        .interactiveDismissDisabled(model.isLoading)
    }
}
