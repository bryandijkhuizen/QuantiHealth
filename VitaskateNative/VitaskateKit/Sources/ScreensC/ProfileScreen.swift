import SwiftUI
import VitaskateUI

// Ontwerp: nieuw, in de lijn van prototype/Settings.dc.html. Eisen: REQUIREMENTS hoofdstuk 14.

/// Rondje met de foto of de initialen.
public struct Avatar: View {
    let initials: String, photo: Image?, size: CGFloat
    public init(initials: String, photo: Image? = nil, size: CGFloat = 72) { self.initials = initials; self.photo = photo; self.size = size }
    public var body: some View {
        ZStack {
            Circle().fill(.raised)
            if let photo { photo.resizable().scaledToFill() }
            else if initials.isEmpty { Icon("M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8ZM4.500 20a7.500 7.500 0 0 1 15 0", size: size * 0.5).foregroundStyle(.muted) }
            else { V(initials).grotesk(size * 0.39).foregroundStyle(.ink) }
        }
        .frame(width: size, height: size).clipShape(Circle())
        .accessibilityHidden(true)
    }
}

public struct ProfileModel {
    public struct Fact: Identifiable {
        public var id: String { title }
        public var title: String, value: String, note: String?
        public init(_ title: String, _ value: String, _ note: String? = nil) { self.title = title; self.value = value; self.note = note }
    }
    public enum Account: Equatable {
        /// Geen account: alles staat alleen op dit toestel.
        case local
        case signedIn(lastSync: String)
        case syncing
        /// Ingelogd, maar de laatste keer synchroniseren lukte niet.
        case failed(String)
    }

    public var name = "", initials = ""
    public var photo: Image?
    public var records: [Fact] = []
    /// Sport, vaste baan, baanlengte.
    public var skating: [Fact] = []
    /// Gewicht, lengte, geboortejaar, geslacht; `note` zegt waar het vandaan komt.
    public var body: [Fact] = []
    public var account = Account.local
    /// Staan er gegevens uit Quantivita in dit profiel.
    public var usesQuantivita = false
    /// Waar na de eerste tik op "Delete account".
    public var confirmingDelete = false
    /// Inloggen kan nog niet, bijvoorbeeld zonder internet. Leeg als het kan.
    public var signInProblem = ""
    public init() {}

    public static let sample: ProfileModel = {
        var m = ProfileModel()
        m.name = "Sanne de Boer"; m.initials = "SB"
        m.records = [.init("Fastest lap", "38.4", "400 m · 14 Dec"), .init("Longest session", "42.8 km", "Weissensee · 28 Jan"),
                     .init("Best average", "31.2 km/h", "12 km · 3 Jan"), .init("This season", "412 km", "36 sessions")]
        m.skating = [.init("Sport", "Ice"), .init("Home rink", "Thialf"), .init("Lap length", "400 m")]
        m.body = [.init("Weight", "64.5 kg", "From Quantivita"), .init("Height", "172 cm", "From another Vita app"),
                  .init("Born", "1994", "From Apple Health"), .init("Sex", "Female", "Entered by you")]
        return m
    }()
    public static let signedIn: ProfileModel = {
        var m = sample
        m.account = .signedIn(lastSync: "Today, 14:32"); m.usesQuantivita = true
        return m
    }()
}

public struct ProfileActions {
    public var back: () -> Void = {}
    public var edit: () -> Void = {}
    public var sync: () -> Void = {}
    public var signOut: () -> Void = {}
    /// Eerste tik vraagt om bevestiging, de tweede verwijdert het account.
    public var deleteAccount: () -> Void = {}
    public var keepAccount: () -> Void = {}
    public init() {}
}

public struct ProfileScreen<AppleButton: View>: View {
    let m: ProfileModel, on: ProfileActions
    let appleButton: AppleButton
    /// `appleButton` is de knop van Apple om in te loggen; de app levert hem aan.
    public init(_ model: ProfileModel, on: ProfileActions = ProfileActions(), @ViewBuilder appleButton: () -> AppleButton) {
        m = model; self.on = on; self.appleButton = appleButton()
    }

    public var body: some View {
        Screen {
            BackBar("Settings", back: on.back) {
                Button(action: on.edit) { T("Edit").inter(16, 600).foregroundStyle(.productText).frame(minWidth: 44, minHeight: 44) }.buttonStyle(.bare)
            }
        } content: {
            HStack(spacing: 16) {
                Avatar(initials: m.initials, photo: m.photo)
                VStack(alignment: .leading, spacing: 4) {
                    (m.name.isEmpty ? T("Your profile") : V(m.name)).grotesk(28, line: 34).accessibilityAddTraits(.isHeader)
                    HStack(spacing: 6) {
                        Circle().fill(m.account == .local ? Tok.muted : Tok.success).frame(width: 8, height: 8)
                        T(m.account == .local ? "Only on this iPhone" : "Signed in with Apple").sm().mut()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 4, bottom: 8, trailing: 4))
            .frame(maxWidth: .infinity, alignment: .leading)

            if !m.records.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    T("Personal records").lbl()
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], alignment: .leading, spacing: 16) {
                        ForEach(m.records) { r in
                            VStack(alignment: .leading, spacing: 2) {
                                T(r.title).sm().mut()
                                V(r.value).grotesk(24, line: 30).foregroundStyle(.productData).lineLimit(1).minimumScaleFactor(0.7)
                                if let note = r.note { V(note).inter(12, line: 16).mut().lineLimit(1) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
                .padding(16).card()
            }

            facts("Skating", m.skating, empty: "Add your sport and home rink")
            facts("About you", m.body, empty: "Add your weight and height, or read them from Apple Health")

            account
        }
    }

    private func facts(_ title: String, _ rows: [ProfileModel.Fact], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            T(title).lbl().padding(.top, 12)
            if rows.isEmpty {
                Button(action: on.edit) { TitledRow(T(empty)) { Chevron() }.row(border: false) }.buttonStyle(.bare)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                TitledRow(T(r.title), r.note.map { T($0) }) { V(r.value).inter(16).foregroundStyle(.ink) }
                    .row(border: i > 0)
                    .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4).card()
    }

    @ViewBuilder private var account: some View {
        VStack(alignment: .leading, spacing: 12) {
            T("Account").lbl()
            switch m.account {
            case .local:
                T("Sign in to keep your profile and sessions when you switch phones. Vitaskate works the same without an account.")
                    .smLines().mut()
                if m.signInProblem.isEmpty { appleButton.frame(height: 52) }
                else { V(m.signInProblem).smLines().foregroundStyle(.danger) }
                T("Your profile and your sessions, with their routes, are then also stored on the Quantivita server. Your other Vita apps can use your name, weight and height. You can delete it all at any time.")
                    .inter(12, line: 16).lineSpacing(1).mut()
            case .signedIn, .syncing, .failed:
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: on.sync) {
                        TitledRow(T(m.account == .syncing ? "Syncing…" : "Sync now"), status) {
                            Icon("M4 12a8 8 0 0 1 13.700-5.600L20 8.500M20 4v4.500h-4.500M20 12a8 8 0 0 1-13.700 5.600L4 15.500M4 20v-4.500h4.500", size: 20)
                                .foregroundStyle(.muted)
                        }
                        .row(border: false)
                    }
                    .buttonStyle(.bare).disabled(m.account == .syncing)
                    TitledRow(T("Shared with your Vita apps"), T("Name, weight, height, birth year and sex")) {
                        Icon("m5 12.500 4.500 4.500L19 7.500", size: 20, width: 2.4).foregroundStyle(.success)
                    }
                    .row().accessibilityElement(children: .combine)
                    if m.usesQuantivita {
                        TitledRow(T("Quantivita"), T("Some of your details come from your Quantivita account")) {
                            Icon("m5 12.500 4.500 4.500L19 7.500", size: 20, width: 2.4).foregroundStyle(.success)
                        }
                        .row().accessibilityElement(children: .combine)
                    }
                    Button(action: on.signOut) { TitledRow(T("Sign out"), T("Everything stays on this iPhone")).row() }.buttonStyle(.bare)
                    Button(action: on.deleteAccount) {
                        TitledRow(T(m.confirmingDelete ? "Tap again to delete" : "Delete account").foregroundStyle(Tok.danger),
                                  T(m.confirmingDelete ? "Removes your profile and sessions from the server. This iPhone keeps its copy."
                                                       : "Removes what Vitaskate stored on the server"))
                        .row()
                    }
                    .buttonStyle(.bare)
                    if m.confirmingDelete {
                        Button(action: on.keepAccount) { T("Keep my account") }.buttonStyle(.sec).padding(.bottom, 12)
                    }
                }
            }
        }
        .padding(16).card()
    }

    private var status: Text {
        switch m.account {
        case let .signedIn(last): return V(last.isEmpty ? L("Not synced yet") : L("Last synced %@", last))
        case let .failed(why): return V(why).foregroundStyle(Tok.danger)
        default: return T("Profile and sessions")
        }
    }
}

/// De knop van Apple zoals hij in het ontwerp staat; in de app staat hier de echte.
public struct AppleButtonPlaceholder: View {
    public init() {}
    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "apple.logo").font(.system(size: 18, weight: .medium))
            T("Sign in with Apple").inter(19, 500)
        }
        .foregroundStyle(Tok(dark: 0x000000, light: 0xFFFFFF))
        .frame(maxWidth: .infinity, minHeight: 52)
        .background(Tok(dark: 0xFFFFFF, light: 0x000000), in: RoundedRectangle(cornerRadius: 12, style: .circular))
    }
}

// MARK: Bewerken

/// Wat er in de velden staat terwijl je typt.
public struct ProfileDraft: Equatable {
    public var name = "", homeRink = "", lapLength = "", weight = "", height = "", birthYear = ""
    /// 0 = ijs, 1 = skeeler
    public var sport = 0
    /// 0 = niet gezegd, 1 = vrouw, 2 = man, 3 = anders
    public var sex = 0
    public init() {}
    public static let sample: ProfileDraft = {
        var d = ProfileDraft()
        d.name = "Sanne de Boer"; d.homeRink = "Thialf"; d.lapLength = "400"; d.weight = "64.5"; d.height = "172"; d.birthYear = "1994"; d.sex = 1
        return d
    }()
}

public struct ProfileEditActions {
    public var cancel: () -> Void = {}
    public var save: () -> Void = {}
    public var readHealth: () -> Void = {}
    public var removePhoto: () -> Void = {}
    public init() {}
}

public struct ProfileEditScreen<PhotoPicker: View>: View {
    @Binding var d: ProfileDraft
    let initials: String, photo: Image?
    /// Melding onder de knop van Apple Gezondheid, zoals "Nothing found in Apple Health".
    let healthNote: String
    let on: ProfileEditActions
    let photoPicker: PhotoPicker
    @Environment(\.vsStatic) private var isStatic

    public init(_ draft: Binding<ProfileDraft>, initials: String, photo: Image? = nil, healthNote: String = "",
                on: ProfileEditActions = ProfileEditActions(), @ViewBuilder photoPicker: () -> PhotoPicker) {
        _d = draft; self.initials = initials; self.photo = photo; self.healthNote = healthNote; self.on = on; self.photoPicker = photoPicker()
    }

    public var body: some View {
        Screen {
            VStack(alignment: .leading, spacing: 0) {
                BackBar("Profile", back: on.cancel)
                T("Edit profile").grotesk(40, line: 44).accessibilityAddTraits(.isHeader)
                    .padding(EdgeInsets(top: 4, leading: 20, bottom: 0, trailing: 20))
            }
        } content: {
            HStack(spacing: 16) {
                Avatar(initials: initials, photo: photo)
                VStack(alignment: .leading, spacing: 4) {
                    photoPicker
                    if photo != nil {
                        Button(action: on.removePhoto) { T("Remove photo").sm().foregroundStyle(.danger).frame(minHeight: 44) }.buttonStyle(.bare)
                    } else {
                        T("The photo stays on this iPhone").sm().mut()
                    }
                }
            }
            .padding(16).card()

            group("You") {
                field("Name", $d.name, prompt: "Your name", border: false).textContentType(.name)
            }

            VStack(alignment: .leading, spacing: 12) {
                T("Sport").lbl()
                Seg([L("Ice"), L("Inline")], selection: $d.sport, label: L("Sport"))
            }
            .padding(16).card()

            group("Skating") {
                field("Home rink", $d.homeRink, prompt: "Name of your rink", border: false)
                field("Lap length", $d.lapLength, prompt: "400", unit: "m", numeric: true)
            }

            group("About you") {
                field("Weight", $d.weight, prompt: "–", unit: "kg", numeric: true, border: false)
                field("Height", $d.height, prompt: "–", unit: "cm", numeric: true)
                field("Born in", $d.birthYear, prompt: "–", numeric: true)
            }

            VStack(alignment: .leading, spacing: 12) {
                T("Sex").lbl()
                Seg([L("Not said"), L("Female"), L("Male"), L("Other")], selection: $d.sex, label: L("Sex"))
                T("Leave it at Not said if you prefer.").inter(12, line: 16).mut()
            }
            .padding(16).card()

            VStack(alignment: .leading, spacing: 8) {
                Button(action: on.readHealth) { T("Read from Apple Health") }.buttonStyle(.sec)
                (healthNote.isEmpty ? T("Fills in weight, height, birth year and sex that you have not typed yourself.") : V(healthNote))
                    .inter(12, line: 16).mut().padding(.horizontal, 4)
            }
        } footer: {
            Button(action: on.save) { T("Save") }.buttonStyle(.pri)
                .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder rows: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            T(title).lbl().padding(.top, 12)
            rows()
        }
        .padding(.horizontal, 16).padding(.vertical, 4).card()
    }

    private func field(_ title: String, _ text: Binding<String>, prompt: String, unit: String? = nil, numeric: Bool = false, border: Bool = true) -> some View {
        HStack(spacing: 12) {
            T(title).inter(16, 600)
            Spacer(minLength: 8)
            Group {
                if isStatic { (text.wrappedValue.isEmpty ? T(prompt).foregroundStyle(Tok.muted) : V(text.wrappedValue)) }
                else {
                    TextField("", text: text, prompt: T(prompt).foregroundStyle(Tok.muted))
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .keyboardType(numeric ? .decimalPad : .default)
                        #endif
                        .accessibilityLabel(T(title))
                }
            }
            .font(VSFont.inter(16)).foregroundStyle(.ink)
            if let unit { V(unit).inter(16).mut() }
        }
        .row(border: border)
    }
}
