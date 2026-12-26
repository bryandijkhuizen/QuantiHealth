import AuthenticationServices
import Foundation
import UIKit
import VitaskateKit
import VitaskateUI

/// De koppeling met Strava: inloggen, en een sessie uploaden met route en rondes.
///
/// De client-ID en het client secret komen uit `Config/Secrets.xcconfig` (niet in git) of uit de
/// build op GitHub. Zonder die twee is Strava in de app niet te zien. Bij de API-applicatie op
/// strava.com/settings/api moet het "Authorization Callback Domain" `localhost` zijn.
@MainActor
final class Strava: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    enum State: Equatable {
        case sending
        case done(Int64?)
        case failed(String)
    }

    struct Failure: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }

    private struct Tokens: Codable {
        var access, refresh: String
        var expires: Date
        var name: String?
    }

    private static func setting(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
    }
    private static let clientID = setting("StravaClientID"), clientSecret = setting("StravaClientSecret")
    private static let redirect = "vitaskate://localhost/strava-callback"
    private static let api: String = {
        let s = setting("StravaAPIBaseURL")
        return s.isEmpty ? "https://www.strava.com/api/v3" : s
    }()

    /// Is de app gebouwd met de gegevens van een Strava-applicatie?
    static var isAvailable: Bool { !clientID.isEmpty && !clientSecret.isEmpty }

    @Published private(set) var connected = false
    @Published private(set) var name: String?
    @Published private(set) var states: [UUID: State] = [:]
    @Published private(set) var connecting = false
    @Published var problem: String?
    /// Nieuwe sessies vanzelf uploaden.
    @Published var auto: Bool { didSet { defaults.set(auto, forKey: "stravaAuto") } }

    private let defaults = UserDefaults.standard
    private var tokens: Tokens? {
        didSet {
            connected = tokens != nil; name = tokens?.name
            if let tokens, let data = try? JSONEncoder().encode(tokens) { Keychain.save(data, "strava") } else { Keychain.delete("strava") }
        }
    }
    private var web: ASWebAuthenticationSession?
    private var busy = false

    override init() {
        auto = defaults.object(forKey: "stravaAuto") as? Bool ?? true
        super.init()
        let stored = Keychain.load("strava").flatMap { try? JSONDecoder().decode(Tokens.self, from: $0) }
        tokens = stored; connected = stored != nil; name = stored?.name
    }

    func state(_ id: UUID) -> State? {
        if let s = states[id] { return s }
        guard defaults.object(forKey: "strava." + id.uuidString) != nil else { return nil }
        let activity = Int64(defaults.string(forKey: "strava." + id.uuidString) ?? "")
        return .done(activity == 0 ? nil : activity)
    }

    // MARK: Koppelen

    func connect() async {
        guard Self.isAvailable, !connecting else { return }
        connecting = true; problem = nil
        defer { connecting = false }
        do {
            let state = UUID().uuidString
            var c = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")!
            c.queryItems = [.init(name: "client_id", value: Self.clientID), .init(name: "redirect_uri", value: Self.redirect),
                            .init(name: "response_type", value: "code"), .init(name: "approval_prompt", value: "auto"),
                            .init(name: "scope", value: "activity:write"), .init(name: "state", value: state)]
            let back = try await authorize(c.url!)
            let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ n: String) -> String? { items.first { $0.name == n }?.value }
            if value("error") != nil { return }      // zelf afgebroken op de pagina van Strava
            guard value("state") == state, let code = value("code") else { throw Failure(text: L("Strava didn’t answer as expected.")) }
            // Het vinkje bij uploaden kan op de pagina van Strava worden uitgezet. Dan heeft koppelen geen zin.
            guard (value("scope") ?? "").contains("activity:write") else { throw Failure(text: L("Allow Vitaskate to upload activities, or it can’t send your sessions.")) }
            let json = try await token(["code": code, "grant_type": "authorization_code"])
            try store(json, name: nil)
            // Alleen wat je vanaf nu rijdt gaat vanzelf mee. Oudere sessies stuur je zelf, per sessie.
            defaults.set(Date.now, forKey: "stravaSince")
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
        } catch { problem = error.localizedDescription }
    }

    func disconnect() async {
        let old = tokens
        tokens = nil
        guard let old else { return }
        var r = URLRequest(url: URL(string: "https://www.strava.com/oauth/deauthorize")!)
        r.httpMethod = "POST"
        r.setValue("Bearer \(old.access)", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: r)
    }

    private func authorize(_ url: URL) async throws -> URL {
        defer { web = nil }
        return try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: url, callbackURLScheme: "vitaskate") { back, error in
                if let back { done.resume(returning: back) } else { done.resume(throwing: error ?? Failure(text: L("Strava didn’t answer as expected."))) }
            }
            s.presentationContextProvider = self
            web = s
            if !s.start() { web = nil; done.resume(throwing: Failure(text: L("Strava didn’t answer as expected."))) }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first ?? scene.map { ASPresentationAnchor(windowScene: $0) } ?? ASPresentationAnchor()
    }

    private func token(_ fields: [String: String]) async throws -> [String: Any] {
        var r = URLRequest(url: URL(string: "https://www.strava.com/api/v3/oauth/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = (fields.merging(["client_id": Self.clientID, "client_secret": Self.clientSecret]) { a, _ in a }).map { .init(name: $0.key, value: $0.value) }
        r.httpBody = Data((c.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
        return try await json(r)
    }

    private func store(_ json: [String: Any], name old: String?) throws {
        guard let access = json["access_token"] as? String, let refresh = json["refresh_token"] as? String,
              let expires = (json["expires_at"] as? NSNumber)?.doubleValue else { throw Failure(text: L("Strava didn’t answer as expected.")) }
        let athlete = json["athlete"] as? [String: Any]
        let full = [athlete?["firstname"], athlete?["lastname"]].compactMap { $0 as? String }.joined(separator: " ")
        tokens = Tokens(access: access, refresh: refresh, expires: Date(timeIntervalSince1970: expires), name: full.isEmpty ? old : full)
    }

    private func access() async throws -> String {
        guard let t = tokens else { throw Failure(text: L("Not connected to Strava.")) }
        if t.expires.timeIntervalSinceNow > 300 { return t.access }
        do {
            try store(try await token(["grant_type": "refresh_token", "refresh_token": t.refresh]), name: t.name)
        } catch let e as HTTPFailure where 400..<500 ~= e.status {
            tokens = nil      // de toegang is bij Strava ingetrokken
            throw Failure(text: L("Not connected to Strava."))
        }
        return tokens?.access ?? ""
    }

    private struct HTTPFailure: LocalizedError {
        var status: Int, text: String
        var errorDescription: String? { text.isEmpty ? L("Strava answered with an error (%@)", String(status)) : text }
    }

    private func json(_ r: URLRequest) async throws -> [String: Any] {
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: r) } catch { throw Failure(text: L("No connection")) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard 200..<300 ~= status else { throw HTTPFailure(status: status, text: (json["error"] as? String) ?? (json["message"] as? String) ?? "") }
        return json
    }

    // MARK: Uploaden

    /// Stuurt wat sinds het koppelen is gereden en nog niet op Strava staat.
    func sendNew(_ library: Library) async {
        guard connected, auto, !busy, let since = defaults.object(forKey: "stravaSince") as? Date else { return }
        for s in library.sessions where s.start >= since && state(s.id) == nil { await send(s, library) }
    }

    /// Een meting die er niet is (kopie uit het account), een nagemaakte sessie of de sessie die nu loopt gaat niet naar Strava.
    func canSend(_ s: SessionSummary) -> Bool {
        connected && !s.isCopy && s.source != .simulation && s.url.lastPathComponent != SessionStore.active?.lastPathComponent
    }

    func send(_ s: SessionSummary, _ library: Library) async {
        guard canSend(s), !busy, states[s.id] != .sending else { return }
        busy = true; states[s.id] = .sending
        defer { busy = false }
        do {
            let url = s.url, laps = s.isTour ? nil : s.lapTimes
            let place = library.rinkName(s.id)
            let rink = library.rinks.first { $0.name == place && $0.latitude != nil && $0.longitude != nil }
            let line = rink.map { (latitude: $0.latitude!, longitude: $0.longitude!) }
            // De richting hoort bij de baan, ook als die geen vastgelegde plek heeft.
            let course = (rink ?? library.rinks.first { $0.name == place })?.course ?? 90
            let file = try await Task.detached(priority: .userInitiated) {
                let r = try RecordingFile.read(url)
                return StravaFile(r, plan: WorkoutPlan(SessionAnalyzer.run(r), duration: r.duration), lapDurations: laps, line: line, course: course)
            }.value

            var about: [String] = []
            if !s.isTour, !s.laps.isEmpty {
                about.append(L("%@ laps of %@ m", "\(s.laps.count)", Show.meters(s.lapLength))
                             + (s.bestLap.map { ", " + L("best lap %@ s", Show.lap($0)) } ?? ""))
            }
            if file.isDrawn && file.hasMap { about.append(L("Indoor rink: the map is drawn from the lap times, not measured with GPS.")) }
            about.append("Vitaskate")
            let type = s.sport == .ice ? "IceSkate" : "InlineSkate"
            var form = Form()
            form.add("data_type", "tcx"); form.add("sport_type", type); form.add("activity_type", type)
            form.add("name", library.place(s)); form.add("description", about.joined(separator: "\n"))
            form.add("external_id", "vitaskate-" + s.syncID)
            form.add(file: file.tcx(), name: s.syncID + ".tcx")

            var r = URLRequest(url: URL(string: Self.api + "/uploads")!)
            r.httpMethod = "POST"
            r.timeoutInterval = 120
            r.setValue("Bearer \(try await access())", forHTTPHeaderField: "Authorization")
            r.setValue("multipart/form-data; boundary=\(form.boundary)", forHTTPHeaderField: "Content-Type")
            r.httpBody = form.body
            var answer = try await json(r)
            // Strava verwerkt het bestand daarna zelf. Meestal twee seconden; we kijken hooguit een minuut.
            for _ in 0..<30 {
                if let done = try finished(answer) { return finish(s.id, done) }
                guard let id = (answer["id_str"] as? String) ?? (answer["id"] as? NSNumber)?.stringValue else { break }
                try await Task.sleep(for: .seconds(2))
                var check = URLRequest(url: URL(string: Self.api + "/uploads/" + id)!)
                check.setValue("Bearer \(try await access())", forHTTPHeaderField: "Authorization")
                answer = try await json(check)
            }
            // Nog bezig bij Strava. De volgende keer vindt Strava hem zelf terug als dubbel, dus er komt er nooit een bij.
            states[s.id] = nil
        } catch let e as HTTPFailure {
            if let done = Self.duplicate(e.text) { finish(s.id, done) } else { states[s.id] = .failed(e.localizedDescription) }
        } catch {
            states[s.id] = .failed(error.localizedDescription)
        }
    }

    private func finish(_ id: UUID, _ activity: Int64?) {
        defaults.set(String(activity ?? 0), forKey: "strava." + id.uuidString)
        states[id] = .done(activity)
    }

    /// Nil zolang Strava nog bezig is. De buitenste optional: klaar of niet; de binnenste: het nummer van de activiteit.
    private func finished(_ answer: [String: Any]) throws -> Int64?? {
        if let error = answer["error"] as? String, !error.isEmpty {
            if let done = Self.duplicate(error) { return done }
            throw Failure(text: error.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression))
        }
        if let id = (answer["activity_id"] as? NSNumber)?.int64Value { return .some(id) }
        return nil
    }

    /// Strava meldt een dubbele upload als fout, met het nummer van de activiteit die er al staat.
    static func duplicate(_ error: String) -> Int64?? {
        guard error.localizedCaseInsensitiveContains("duplicate") else { return nil }
        let id = error.firstMatch(of: #/activit(?:y|ies)[\s\/]+(\d+)/#).flatMap { Int64($0.1) }
        return .some(id)
    }

    /// De regel onder een sessie. Nil als er niets te sturen valt.
    func row(_ s: SessionSummary) -> (note: String, done: Bool)? {
        guard Self.isAvailable, canSend(s) || state(s.id) != nil else { return nil }
        switch state(s.id) {
        case nil: return (L("Tap to send this session"), false)
        case .sending: return (L("Sending…"), false)
        case .done(let activity): return (activity == nil ? L("On Strava") : L("On Strava. Tap to open."), true)
        case .failed(let why): return (L("Not sent: %@. Tap to try again.", why.hasSuffix(".") ? String(why.dropLast()) : why), false)
        }
    }

    func tap(_ s: SessionSummary, _ library: Library) {
        if case .done = state(s.id) { open(s.id) } else { Task { await send(s, library) } }
    }

    func open(_ id: UUID) {
        guard case .done(let activity?) = state(id), let url = URL(string: "https://www.strava.com/activities/\(activity)") else { return }
        UIApplication.shared.open(url)
    }

    private struct Form {
        let boundary = "Vitaskate-" + UUID().uuidString
        private(set) var data = Data()
        var body: Data { data + Data("--\(boundary)--\r\n".utf8) }
        mutating func add(_ name: String, _ value: String) {
            data += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        mutating func add(file: Data, name: String) {
            data += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: application/xml\r\n\r\n".utf8)
            data += file + Data("\r\n".utf8)
        }
    }
}
