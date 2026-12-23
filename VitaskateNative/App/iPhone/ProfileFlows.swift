import AuthenticationServices
import PhotosUI
import SwiftUI
import VitaskateKit
import VitaskateUI
import ScreensC

extension Profile.Origin {
    var note: String {
        switch self {
        case .typed: return L("Entered by you")
        case .quantivita: return L("From Quantivita")
        case .health: return L("From Apple Health")
        case .vita: return L("From another Vita app")
        }
    }
}

extension Account {
    var status: String { L(signedIn ? "Signed in with Apple" : "Only on this iPhone") }
    var photoImage: Image? { photo.map { Image(uiImage: $0) } }
}

/// Het profiel: records, schaatsgegevens, lichaamsgegevens en het account.
struct ProfileFlow: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var account: Account
    @Environment(\.colorScheme) private var scheme
    var back: () -> Void
    var open: (Route) -> Void
    @State private var confirming = false

    var body: some View {
        var m = ProfileModel(), on = ProfileActions()
        let _ = {
            let p = account.profile
            m.name = p.name; m.initials = p.initials; m.photo = account.photoImage
            m.records = records()
            let sport = library.sport
            m.skating = [.init("Sport", L(sport == .ice ? "Ice" : "Inline"))]
            if let rink = p.homeRink.isEmpty ? library.rink(for: sport)?.name : p.homeRink { m.skating.append(.init("Home rink", rink)) }
            if let length = p.lapLength ?? library.rink(for: sport)?.length { m.skating.append(.init("Lap length", Show.meters(length) + " m")) }
            if let v = p.weightKg { m.body.append(.init("Weight", Show.one(v) + " kg", p.origins["weightKg"]?.note)) }
            if let v = p.heightCm { m.body.append(.init("Height", "\(Int(v)) cm", p.origins["heightCm"]?.note)) }
            if let v = p.birthYear { m.body.append(.init("Born", String(v), p.origins["birthYear"]?.note)) }
            if let v = p.sex { m.body.append(.init("Sex", L(v == .female ? "Female" : (v == .male ? "Male" : "Other")), p.origins["sex"]?.note)) }
            if !account.signedIn { m.account = .local; m.signInProblem = "" }
            else if account.syncing { m.account = .syncing }
            else if let problem = account.problem { m.account = .failed(problem) }
            else { m.account = .signedIn(lastSync: account.lastSync.map { Show.day($0) + ", " + Show.time($0) } ?? "") }
            m.usesQuantivita = account.usesQuantivita
            m.confirmingDelete = confirming
            on.back = back; on.edit = { open(.editProfile) }
            on.sync = { Task { await account.sync(library, force: true) } }
            on.signOut = { Task { await account.signOut() } }
            // PR-11: pas bij de tweede tik.
            on.deleteAccount = { if confirming { Task { if await account.deleteAccount() { confirming = false } } } else { confirming = true } }
            on.keepAccount = { confirming = false }
        }()
        ProfileScreen(m, on: on) {
            VStack(alignment: .leading, spacing: 8) {
                SignInWithAppleButton(.signIn) { account.prepare($0) } onCompletion: { result in Task { await account.finish(result, library: library) } }
                    .signInWithAppleButtonStyle(scheme == .dark ? .white : .black)
                    .frame(height: 52).clipShape(RoundedRectangle(cornerRadius: 12, style: .circular))
                    .id(scheme)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !account.signedIn, let problem = account.problem {
                V(problem).sm().foregroundStyle(Tok.danger).padding(12).frame(maxWidth: .infinity)
                    .background(Tok.surface).accessibilityAddTraits(.isStaticText)
            }
        }
    }

    private func records() -> [ProfileModel.Fact] {
        let sport = library.sport
        let r = PersonalRecords(library.sessions.map {
            .init(id: $0.id, start: $0.start, sport: $0.sport, isTour: $0.isTour, lapLength: $0.lapLength,
                  distance: $0.distance, movingTime: $0.movingTime, bestLap: $0.bestLap)
        }, sport: sport)
        guard r.sessions > 0 else { return [] }
        func place(_ id: UUID) -> String { library.sessions.first { $0.id == id }.map { library.place($0) } ?? "" }
        func note(_ lead: String, _ date: Date) -> String { (lead.isEmpty ? "" : lead + " · ") + Show.day(date) }
        var facts: [ProfileModel.Fact] = []
        if let lap = r.fastestLap, let length = r.fastestLapLength { facts.append(.init("Fastest lap", Show.lap(lap.value), note(Show.meters(length) + " m", lap.date))) }
        if let long = r.longestSession { facts.append(.init("Longest session", Show.km(long.value) + " km", note(place(long.session), long.date))) }
        if let fast = r.fastestAverage { facts.append(.init("Best average", Show.speed(fast.value) + " km/h", note(place(fast.session), fast.date))) }
        let season = library.season(sport)
        facts.append(.init("This season", Show.km(season.reduce(0) { $0 + $1.distance }) + " km", L("%@ sessions", String(season.count))))
        return facts
    }
}

struct ProfileEditFlow: View {
    @EnvironmentObject private var library: Library
    @EnvironmentObject private var account: Account
    var back: () -> Void
    @State private var draft = ProfileDraft()
    @State private var start = ProfileDraft()
    @State private var loaded = false
    @State private var picked: PhotosPickerItem?
    @State private var healthNote = ""

    var body: some View {
        var on = ProfileEditActions()
        let _ = {
            on.cancel = back
            on.save = { save(); back() }
            on.removePhoto = { account.setPhoto(nil) }
            on.readHealth = { Task {
                save()
                let found = await account.readHealth()
                load()
                healthNote = L(found ? "Read from Apple Health. What you typed yourself is kept." : "Nothing found in Apple Health, or Vitaskate may not read it.")
            } }
        }()
        ProfileEditScreen($draft, initials: account.profile.initials, photo: account.photoImage, healthNote: healthNote, on: on) {
            PhotosPicker(selection: $picked, matching: .images) {
                T(account.photo == nil ? "Choose photo" : "Change photo").inter(16, 600).foregroundStyle(.productText).frame(minHeight: 44)
            }
        }
        .onAppear { if !loaded { load(); loaded = true } }
        .onChange(of: picked) { _, item in
            Task { if let data = try? await item?.loadTransferable(type: Data.self), let image = UIImage(data: data) { account.setPhoto(image) } }
        }
    }

    private func number(_ v: Double?) -> String { v.map { $0 == $0.rounded() ? String(Int($0)) : Show.one($0) } ?? "" }

    private func load() {
        let p = account.profile
        var d = ProfileDraft()
        d.name = p.name; d.homeRink = p.homeRink; d.lapLength = number(p.lapLength)
        d.weight = number(p.weightKg); d.height = number(p.heightCm); d.birthYear = p.birthYear.map { String($0) } ?? ""
        d.sport = library.sport == .ice ? 0 : 1
        d.sex = p.sex.map { $0 == .female ? 1 : ($0 == .male ? 2 : 3) } ?? 0
        draft = d; start = d
    }

    /// Alleen wat je in dit scherm veranderd hebt telt als zelf ingevuld.
    private func save() {
        func value(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")) }
        var p = account.profile
        if draft.name != start.name { p.type(\.name, draft.name.trimmingCharacters(in: .whitespaces), field: "name") }
        if draft.weight != start.weight { p.type(\.weightKg, value(draft.weight).flatMap { (20...300).contains($0) ? $0 : nil }, field: "weightKg") }
        if draft.height != start.height { p.type(\.heightCm, value(draft.height).flatMap { (80...250).contains($0) ? $0 : nil }, field: "heightCm") }
        if draft.birthYear != start.birthYear {
            let year = Int(draft.birthYear.trimmingCharacters(in: .whitespaces)).flatMap { (1900...Calendar.current.component(.year, from: .now)).contains($0) ? $0 : nil }
            p.type(\.birthYear, year, field: "birthYear")
        }
        if draft.sex != start.sex { p.type(\.sex, [nil, .female, .male, .other][draft.sex], field: "sex") }
        if draft.homeRink != start.homeRink { p.type(\.homeRink, draft.homeRink.trimmingCharacters(in: .whitespaces)) }
        if draft.lapLength != start.lapLength { p.type(\.lapLength, value(draft.lapLength).flatMap { (50...2000).contains($0) ? $0 : nil }) }
        let sport: Sport = draft.sport == 0 ? .ice : .inline
        if draft.sport != start.sport || p.sport == nil { p.type(\.sport, sport); library.sport = sport }
        account.profile = p
        start = draft
        Task { await account.sync(library, force: true) }
    }
}
