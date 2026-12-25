import AuthenticationServices
import SwiftUI

/// The first screen: sign in with the Apple ID that Quantivita on the iPhone uses.
struct SignInView: View {
    @Environment(AppState.self) private var state
    @Environment(\.colorScheme) private var scheme
    @State private var nonce = ""
    @State private var busy = false

    var body: some View {
        VStack(spacing: 18) {
            Image("Logo").resizable().interpolation(.high).frame(width: 64, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous)).accessibilityHidden(true)
            Text("Quantivita").font(QVFont.head(40)).tracking(-0.8).foregroundStyle(QV.ink)
            Text("Your training on the Mac. Sign in with the Apple ID you use for Quantivita on your iPhone. This Mac can only read your data.")
                .font(QVFont.text()).foregroundStyle(QV.muted).multilineTextAlignment(.center).lineSpacing(3)
                .frame(maxWidth: 400)
            SignInWithAppleButton(.signIn) { request in
                nonce = ServerClient.randomNonce()
                request.requestedScopes = []
                request.nonce = ServerClient.sha256(nonce)
            } onCompletion: { result in
                switch result {
                case .success(let authorization):
                    guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                          let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
                        state.signInMessage = "Apple did not return a sign-in token."
                        return
                    }
                    busy = true
                    Task {
                        await state.signIn(identityToken: token, nonce: nonce)
                        busy = false
                    }
                case .failure(let error):
                    // Closing the sheet is not an error worth showing.
                    if (error as? ASAuthorizationError)?.code != .canceled { state.signInMessage = "Sign in with Apple did not finish. Try again." }
                }
            }
            .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
            .frame(width: 260, height: 40)
            .disabled(busy)
            .padding(.top, 6)
            if busy {
                Text("Signing in").font(QVFont.text(13)).foregroundStyle(QV.muted)
            } else if let message = state.signInMessage {
                Text(message).font(QVFont.text(13)).foregroundStyle(QV.warn).multilineTextAlignment(.center).frame(maxWidth: 400)
            }
            LinkButton(title: "Look around with sample data") { state.showSample() }.padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
