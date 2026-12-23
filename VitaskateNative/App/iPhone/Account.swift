import AuthenticationServices
import CryptoKit
import HealthKit
import Security
import SwiftUI
import VitaskateKit
import VitaskateUI

/// Wat we na het inloggen bewaren: bij welk account dit toestel hoort en het bewijs daarvan.
struct CloudSession: Codable, Equatable {
    var accountId: String
    var token: String
}

/// Het bewijs staat in de sleutelhanger, niet in de instellingen (PR-7).
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "com.bryandijkh.vitaskate.account", kSecAttrAccount as String: key]
    }
    static func load(_ key: String) -> Data? {
        var q = query(key); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }
    static func save(_ data: Data, _ key: String) {
        SecItemDelete(query(key) as CFDictionary)
        var q = query(key); q[kSecValueData as String] = data
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
    static func delete(_ key: String) { SecItemDelete(query(key) as CFDictionary) }
}

struct CloudError: LocalizedError {
    var status: Int
    var errorDescription: String? { status == 0 ? L("No connection") : L("The server answered with an error (%@)", String(status)) }
}

/// De gesprekken met de Quantivita-server. Dezelfde server als de Quantivita-app gebruikt.
struct Cloud {
    /// Bij het testen te wijzigen met `-VitaskateAPIBaseURL https://…`; een uitgebrachte app gebruikt altijd deze.
    static let baseURL: URL = {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "VitaskateAPIBaseURL"), let url = URL(string: s) { return url }
        #endif
        return URL(string: "https://api.quantivita.bryandijkh.com")!
    }()

    var session: CloudSession?

    @discardableResult
    func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        let prefix = session.map { "/api/users/\($0.accountId)" } ?? ""
        var request = URLRequest(url: URL(string: Self.baseURL.absoluteString + (path.hasPrefix("/api/") ? path : prefix + path))!)
        request.httpMethod = method
        request.timeoutInterval = 20
        if let token = session?.token, !path.hasPrefix("/api/") { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.shared.data(for: request) } catch { throw CloudError(status: 0) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard 200..<300 ~= status else { throw CloudError(status: status) }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}

private let iso: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
}()

/// Het profiel en, als je inlogt, het account (hoofdstuk 14).
@MainActor
final class Account: ObservableObject {
    static let app = "vitaskate"

    @Published var profile: Profile { didSet { if profile != oldValue { store() } } }
    @Published private(set) var photo: UIImage?
    @Published private(set) var session: CloudSession?
    @Published private(set) var syncing = false
    /// Waarom de laatste keer inloggen of synchroniseren niet lukte.
    @Published private(set) var problem: String?
    @Published private(set) var lastSync: Date?

    var signedIn: Bool { session != nil }
    var usesQuantivita: Bool { profile.origins.values.contains(.quantivita) }

    private let defaults = UserDefaults.standard
    private var nonce = ""
    private var photoURL: URL { URL.applicationSupportDirectory.appending(path: "profielfoto.jpg") }

    init() {
        profile = defaults.data(forKey: "profile").flatMap { try? JSONDecoder().decode(Profile.self, from: $0) } ?? Profile()
        session = Keychain.load("session").flatMap { try? JSONDecoder().decode(CloudSession.self, from: $0) }
        lastSync = defaults.object(forKey: "lastSync") as? Date
        photo = UIImage(contentsOfFile: photoURL.path)
    }

    private func store() { defaults.set(try? JSONEncoder().encode(profile), forKey: "profile") }

    func setPhoto(_ image: UIImage?) {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        if let data = image?.preparingThumbnail(of: CGSize(width: 400, height: 400))?.jpegData(compressionQuality: 0.85) {
            try? data.write(to: photoURL, options: .atomic)
            photo = UIImage(data: data)
        } else {
            try? FileManager.default.removeItem(at: photoURL)
            photo = nil
        }
    }

    // MARK: Inloggen met Apple (PR-6)

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        nonce = bytes.map { String(format: "%02x", $0) }.joined()
        request.requestedScopes = [.fullName]
        // Apple krijgt de hash, de server krijgt het getal zelf en controleert dat ze bij elkaar horen.
        request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func finish(_ result: Result<ASAuthorization, Error>, library: Library) async {
        problem = nil
        guard case let .success(auth) = result else {
            if case let .failure(error) = result, (error as? ASAuthorizationError)?.code != .canceled { problem = L("Signing in did not work. Try again.") }
            return
        }
        guard let credential = auth.credential as? ASAuthorizationAppleIDCredential,
              let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
            problem = L("Signing in did not work. Try again."); return
        }
        do {
            let answer = try await Cloud().send("POST", "/api/auth/apple/app-session", ["app": Self.app, "identityToken": token, "nonce": nonce])
            guard let accountId = answer["accountId"] as? String, let appToken = answer["token"] as? String else { throw CloudError(status: 500) }
            let new = CloudSession(accountId: accountId, token: appToken)
            if let data = try? JSONEncoder().encode(new) { Keychain.save(data, "session") }
            session = new
            // Apple geeft de naam alleen de eerste keer. We nemen hem over als er nog geen staat.
            if profile.name.isEmpty, let name = credential.fullName.map({ PersonNameComponentsFormatter().string(from: $0) }), !name.isEmpty {
                profile.type(\.name, name, field: "name")
            }
            await sync(library, force: true)
        } catch {
            problem = error.localizedDescription
        }
    }

    func signOut() async {
        try? await Cloud(session: session).send("POST", "/vita/sign-out")
        forgetSession()
    }

    /// Haalt alles van Vitaskate van de server. Wat op dit toestel staat blijft staan (PR-11).
    func deleteAccount() async -> Bool {
        do { try await Cloud(session: session).send("DELETE", "/vita/apps/\(Self.app)") }
        catch { problem = error.localizedDescription; return false }
        forgetSession()
        return true
    }

    private func forgetSession() {
        Keychain.delete("session")
        session = nil; problem = nil; lastSync = nil
        listening?.cancel(); listening = nil
        defaults.removeObject(forKey: "lastSync")
    }

    // MARK: Synchroniseren (PR-8, PR-9)

    private var lastAttempt = Date.distantPast

    /// - Parameter force: ook als er net nog gesynchroniseerd is.
    func sync(_ library: Library, force: Bool = false) async {
        // Komt er iets binnen terwijl er al gesynchroniseerd wordt, dan volgt er daarna nog een ronde.
        if syncing { if force { again = true }; return }
        guard session != nil, force || Date.now.timeIntervalSince(lastAttempt) > 30 else { return }
        repeat {
            again = false
            await syncOnce(library)
        } while again && session != nil
    }

    private var again = false

    private func syncOnce(_ library: Library) async {
        guard let session else { return }
        lastAttempt = .now
        syncing = true
        defer { syncing = false }
        let cloud = Cloud(session: session)
        do {
            // Het profiel dat alle Vita-apps delen: alleen wat hier zelf is ingevuld gaat erheen.
            var fields: [String: Any] = [:]
            for (field, shared) in profile.shared(by: Self.app) {
                let value: Any = shared.value.map { v in ["name", "sex"].contains(field) ? v : (Double(v) ?? v) as Any } ?? NSNull()
                fields[field] = ["value": value, "updatedAt": iso.string(from: shared.updatedAt)]
            }
            let answer = try await cloud.send("PUT", "/vita/profile", ["fields": fields])
            var next = profile
            var theirs: [String: Profile.Shared] = [:]
            for (field, raw) in answer["fields"] as? [String: [String: Any]] ?? [:] {
                guard let at = (raw["updatedAt"] as? String).flatMap(iso.date) else { continue }
                let value: String? = raw["value"] is NSNull || raw["value"] == nil ? nil : "\(raw["value"]!)"
                theirs[field] = .init(value: value, updatedAt: at, by: raw["by"] as? String ?? "")
            }
            next.adopt(theirs, app: Self.app)
            if let q = answer["quantivita"] as? [String: Any] {
                next.fill(from: .init(weightKg: q["weightKg"] as? Double, weightDate: (q["weightMeasuredAt"] as? String).flatMap(Self.measured), heightCm: q["heightCm"] as? Double, birthYear: q["birthYear"] as? Int,
                                      sex: (q["biologicalSex"] as? String).flatMap { Profile.Sex(rawValue: $0.lowercased()) }), origin: .quantivita)
            }

            // Sport, vaste baan en baanlengte: het laatst gewijzigde wint in zijn geheel.
            let state = try await cloud.send("GET", "/vitaskate")
            let prefs = state["prefs"] as? [String: Any]
            let theirTime = (prefs?["updatedAt"] as? String).flatMap(iso.date) ?? .distantPast
            if let prefs, theirTime.timeIntervalSince(next.updatedAt) > 0.001 {
                next.sport = (prefs["sport"] as? String).flatMap(Sport.init)
                next.homeRink = prefs["homeRink"] as? String ?? ""
                next.lapLength = prefs["lapLength"] as? Double
                next.updatedAt = theirTime
                if let sport = next.sport { library.sport = sport }
            } else if next.updatedAt.timeIntervalSince(theirTime) > 0.001, next.updatedAt.timeIntervalSince1970 > 0 {
                try await cloud.send("PUT", "/vitaskate/prefs", [
                    "sport": next.sport?.rawValue ?? NSNull(), "homeRink": next.homeRink, "lapLength": next.lapLength ?? NSNull(),
                    "updatedAt": iso.string(from: next.updatedAt)])
            }
            profile = next

            // Sessies.
            let remote = (state["sessions"] as? [[String: Any]] ?? []).compactMap { r in
                (r["id"] as? String).map { SessionSyncPlan.Remote(id: $0, revision: r["revision"] as? String, deleted: r["deleted"] as? Bool ?? false) }
            }
            let own = library.sessions.filter { !$0.isCopy }
            let byID = Dictionary(library.sessions.map { ($0.syncID, $0) }, uniquingKeysWith: { a, _ in a })
            let plan = SessionSyncPlan(local: Dictionary(own.map { ($0.syncID, $0.revision) }, uniquingKeysWith: { a, _ in a }),
                                       copies: library.copyRevisions, deleted: library.deletedIDs, remote: remote)
            for id in plan.deleteRemote { try await cloud.send("DELETE", "/vitaskate/sessions/\(id)") }
            for id in plan.upload {
                guard let s = byID[id], let json = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) else { continue }
                let revision = s.isCopy ? (library.copyRevisions[id] ?? s.revision) : s.revision
                try await cloud.send("PUT", "/vitaskate/sessions/\(id)", ["revision": revision, "session": json])
            }
            for id in plan.download {
                let got = try await cloud.send("GET", "/vitaskate/sessions/\(id)")
                guard let revision = got["revision"] as? String, let raw = got["session"],
                      let data = try? JSONSerialization.data(withJSONObject: raw),
                      let s = try? JSONDecoder().decode(SessionSummary.self, from: data) else { continue }
                library.storeCopy(s, revision: revision)
            }
            for id in plan.deleteLocal { library.removeAfterSync(id) }
            library.finishSync(deleted: plan.deleteRemote + remote.filter(\.deleted).map(\.id))

            lastSync = .now
            defaults.set(lastSync, forKey: "lastSync")
            problem = nil
        } catch let error as CloudError where error.status == 401 {
            // Het bewijs geldt niet meer, bijvoorbeeld omdat het account op een ander toestel is verwijderd.
            forgetSession()
        } catch {
            problem = error.localizedDescription
        }
    }

    // MARK: Live (PR-13)

    private var listening: Task<Void, Never>?

    /// Houdt één verbinding met de server open zolang de app in beeld is. De server meldt daarop
    /// direct dat er iets veranderd is (profiel, Quantivita, sessies); dan halen we het meteen op.
    /// Valt de verbinding weg, dan proberen we het opnieuw, met steeds iets meer tussenpoos.
    func listen(_ library: Library, active: Bool) {
        listening?.cancel()
        listening = nil
        guard active, session != nil else { return }
        listening = Task { [weak self] in
            var failures = 0
            while !Task.isCancelled, let session = self?.session {
                var request = URLRequest(url: URL(string: Cloud.baseURL.absoluteString + "/api/users/\(session.accountId)/vita/events")!)
                request.setValue("Bearer \(session.token)", forHTTPHeaderField: "Authorization")
                request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                // De server stuurt elke 25 seconden een regel; blijft het langer stil, dan is de verbinding weg.
                request.timeoutInterval = 70
                do {
                    let (bytes, response) = try await URLSession.shared.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    // 401: het bewijs geldt niet meer; de gewone synchronisatie ruimt dat op. 404: een server zonder live.
                    if status == 401 { await self?.sync(library, force: true); return }
                    guard status == 200 else { throw CloudError(status: status) }
                    // Wat er veranderde terwijl er geen verbinding was, halen we nu op.
                    if failures > 0 { await self?.sync(library, force: true) }
                    failures = 0
                    for try await line in bytes.lines where LiveUpdates.event(in: line) != nil {
                        await self?.sync(library, force: true)
                    }
                } catch {
                    if Task.isCancelled { return }
                }
                failures += 1
                try? await Task.sleep(for: .seconds(LiveUpdates.retryDelay(after: failures)))
            }
        }
    }

    /// Quantivita geeft de meetdatum als tijdstip of als dag ("2026-12-21").
    static func measured(_ text: String) -> Date? {
        if let date = iso.date(from: text) ?? ISO8601DateFormatter().date(from: text) { return date }
        let day = ISO8601DateFormatter()
        day.formatOptions = [.withFullDate]
        return day.date(from: String(text.prefix(10)))
    }

    // MARK: Apple Gezondheid (PR-4)

    /// Leest gewicht, lengte, geboortejaar en geslacht. Vraagt daar eerst toestemming voor. Geeft terug of er iets gevonden is.
    func readHealth() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        let store = WorkoutSaver.store
        let mass = HKQuantityType(.bodyMass), height = HKQuantityType(.height)
        let types: Set<HKObjectType> = [mass, height, HKCharacteristicType(.dateOfBirth), HKCharacteristicType(.biologicalSex)]
        guard (try? await store.requestAuthorization(toShare: [], read: types)) != nil else { return false }
        func latest(_ type: HKQuantityType, _ unit: HKUnit) async -> (value: Double, date: Date)? {
            await withCheckedContinuation { done in
                let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1,
                                          sortDescriptors: [NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)]) { _, samples, _ in
                    done.resume(returning: (samples?.first as? HKQuantitySample).map { ($0.quantity.doubleValue(for: unit), $0.endDate) })
                }
                store.execute(query)
            }
        }
        var body = Profile.Body()
        let weight = await latest(mass, .gramUnit(with: .kilo))
        body.weightKg = weight?.value; body.weightDate = weight?.date
        body.heightCm = await latest(height, .meterUnit(with: .centi))?.value
        body.birthYear = (try? store.dateOfBirthComponents())?.year
        switch (try? store.biologicalSex())?.biologicalSex {
        case .female: body.sex = .female
        case .male: body.sex = .male
        case .other: body.sex = .other
        default: break
        }
        let found = body != Profile.Body()
        var next = profile
        next.fill(from: body, origin: .health)
        profile = next
        return found
    }
}
