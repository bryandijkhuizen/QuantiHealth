import SwiftUI

enum ProgressaLegal {
    static let privacy = URL(string: "https://progressa-app.com/privacy")!
    static let terms = URL(string: "https://progressa-app.com/terms")!
    /// The same age as in the terms and in the App Store.
    static let minimumAge = 16

    static func latestBirthdate(now: Date = .now) -> Date { Calendar.current.date(byAdding: .year, value: -minimumAge, to: now)! }
    static func isOldEnough(_ birthdate: Date, now: Date = .now) -> Bool {
        Calendar.current.startOfDay(for: birthdate) <= Calendar.current.startOfDay(for: latestBirthdate(now: now))
    }
}

/// Remembers on this device who accepted which version of the terms and the privacy policy.
struct LegalConsentStore {
    /// Raise this when a change needs a new yes from everyone.
    /// 2: the text said there were no ads; since 2.12.0 the free version shows them.
    static let version = 2
    var defaults: UserDefaults = .standard

    private func key(_ userId: String) -> String { "progressa.legal.consent.\(userId)" }

    func isGiven(by userId: String) -> Bool { defaults.integer(forKey: key(userId)) >= Self.version }
    func give(by userId: String) { defaults.set(Self.version, forKey: key(userId)) }
}

/// The line under the ways to make an account.
struct ProgressaLegalNote: View {
    var body: some View {
        Text("Read our [Terms of Service](https://progressa-app.com/terms) and [Privacy Policy](https://progressa-app.com/privacy).")
            .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }
}

/// Asked once after signing in, before the rest of the app opens.
struct ProgressaConsentView: View {
    let onAgree: () -> Void
    let onSignOut: () -> Void
    @State private var acceptsTerms = false
    @State private var allowsHealthData = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PGSpacing.xl) {
                PGLogoMark(size: 56).padding(.top, PGSpacing.xxl)
                VStack(alignment: .leading, spacing: PGSpacing.sm) {
                    Text("Your data in Progressa").font(PGFont.largeTitle()).foregroundStyle(PGColor.ink)
                    Text("Progressa stores your workouts, heart rate, body measurements and supplements in your account, so you can see your progress. We don't sell your data. Without Progressa Pro you see a few ads from Google. They are never personalized, and Google never gets your workouts or health data.")
                        .font(PGFont.body()).foregroundStyle(PGColor.muted)
                }
                VStack(alignment: .leading, spacing: PGSpacing.lg) {
                    Toggle("I'm \(ProgressaLegal.minimumAge) or older and accept the Terms of Service.", isOn: $acceptsTerms)
                    Toggle("Progressa may store my health data, as described in the Privacy Policy.", isOn: $allowsHealthData)
                }
                .font(PGFont.body()).foregroundStyle(PGColor.ink)
                VStack(alignment: .leading, spacing: 0) {
                    Link("Terms of Service", destination: ProgressaLegal.terms).frame(minHeight: 44)
                    Link("Privacy Policy", destination: ProgressaLegal.privacy).frame(minHeight: 44)
                }
                .font(PGFont.captionBold())
                VStack(spacing: PGSpacing.md) {
                    Button("Continue", action: onAgree)
                        .buttonStyle(.pgPrimary).disabled(!acceptsTerms || !allowsHealthData)
                    Button("Sign out", action: onSignOut)
                        .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                }
                Text("You can withdraw your permission by deleting your data or your account.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
            .padding(.horizontal, PGSpacing.xl).padding(.bottom, PGSpacing.xxl)
        }
        .pgScreen()
    }
}
