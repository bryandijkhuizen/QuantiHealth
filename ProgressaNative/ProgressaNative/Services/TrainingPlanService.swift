import Foundation

/// What changed on this phone since the last copy from the server. Only this is uploaded, never
/// the whole library, so an old copy cannot overwrite what changed elsewhere.
struct PlanChanges: Encodable, Equatable {
    struct Sessions: Encodable, Equatable {
        var added: [ScheduledSession] = []
        var updated: [ScheduledSession] = []
        var removedIds: [String] = []
    }
    struct Templates: Encodable, Equatable {
        var added: [TrainingPlanTemplate] = []
        var removedIds: [String] = []
    }
    var plans: [TrainingPlan] = []
    var deletedPlanIds: [String] = []
    var sessions = Sessions()
    var templates = Templates()
    var assistantMaySchedule: Bool?

    var isEmpty: Bool { self == PlanChanges() }

    init() {}

    init(from base: TrainingPlanLibrary, to current: TrainingPlanLibrary) {
        let basePlans = Dictionary(base.plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let baseSessions = Dictionary(base.sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let planIds = Set(current.plans.map(\.id)), sessionIds = Set(current.sessions.map(\.id)), templateIds = Set(current.templates.map(\.id))
        plans = current.plans.filter { plan in basePlans[plan.id].map { !plan.hasSameContent(as: $0) } ?? true }
        deletedPlanIds = base.plans.map(\.id).filter { !planIds.contains($0) }
        sessions.added = current.sessions.filter { baseSessions[$0.id] == nil }
        sessions.updated = current.sessions.filter { session in baseSessions[session.id].map { $0 != session } ?? false }
        sessions.removedIds = base.sessions.map(\.id).filter { !sessionIds.contains($0) }
        let baseTemplates = Set(base.templates.map(\.id))
        templates.added = current.templates.filter { !baseTemplates.contains($0.id) }
        templates.removedIds = base.templates.map(\.id).filter { !templateIds.contains($0) }
        if base.assistantMaySchedule != current.assistantMaySchedule { assistantMaySchedule = current.assistantMaySchedule }
    }

    /// These changes on top of a newer copy from the server. Changes to `skipping` plans are left
    /// out, and nothing that was removed on the server comes back. `isNew` tells which plans the
    /// server has not seen yet.
    func applied(to library: TrainingPlanLibrary, skipping: Set<String> = [], isNew: (String) -> Bool) -> TrainingPlanLibrary {
        var result = library
        for plan in plans where !skipping.contains(plan.id) {
            if let index = result.plans.firstIndex(where: { $0.id == plan.id }) {
                var next = plan
                let server = result.plans[index]
                next.revision = server.revision; next.updatedAt = server.updatedAt; next.editedByUserAt = server.editedByUserAt
                result.plans[index] = next
            } else if isNew(plan.id) { result.plans.append(plan) }
        }
        result.plans.removeAll { deletedPlanIds.contains($0.id) }
        let planIds = Set(result.plans.map(\.id))
        func allowed(_ session: ScheduledSession) -> Bool { session.planId.map { planIds.contains($0) && !skipping.contains($0) } ?? true }
        result.sessions.removeAll { sessions.removedIds.contains($0.id) && allowed($0) }
        for session in sessions.updated where allowed(session) {
            if let index = result.sessions.firstIndex(where: { $0.id == session.id }) { result.sessions[index] = session }
        }
        for session in sessions.added where allowed(session) && !result.sessions.contains(where: { $0.id == session.id }) { result.sessions.append(session) }
        result.sessions.removeAll { $0.planId.map { !planIds.contains($0) } ?? false }
        result.templates.removeAll { templates.removedIds.contains($0.id) }
        for template in templates.added where !result.templates.contains(where: { $0.id == template.id }) { result.templates.append(template) }
        if let assistantMaySchedule { result.assistantMaySchedule = assistantMaySchedule }
        return result
    }
}

struct PlanSyncResponse: Decodable {
    var plans: [TrainingPlan]
    var sessions: [ScheduledSession]
    var templates: [TrainingPlanTemplate]
    var proposals: [PlanChangeProposal]
    var conflicts: [String]?
    var assistantMaySchedule: Bool?

    var library: TrainingPlanLibrary {
        TrainingPlanLibrary(plans: plans, sessions: sessions, templates: templates, proposals: proposals, assistantMaySchedule: assistantMaySchedule ?? false)
    }
}

enum PlanProposalAction: String { case accept, dismiss, undo }

protocol TrainingPlanServing {
    func fetch(session: ProgressaSession) async throws -> PlanSyncResponse
    func upload(_ changes: PlanChanges, session: ProgressaSession) async throws -> PlanSyncResponse
    func respond(to proposalId: String, action: PlanProposalAction, changeIndexes: [Int]?, session: ProgressaSession) async throws -> PlanSyncResponse
}

/// The plan library lives on the Quantivita server, shared with Quantivita and AI assistants. The
/// Progressa sign-in says whose it is; there is no account id to send.
final class TrainingPlanService: TrainingPlanServing {
    private let baseURL: URL
    private let urlSession: URLSession

    init(bundle: Bundle = .main, baseURL: URL? = nil, urlSession: URLSession = .shared) {
        self.baseURL = baseURL
            ?? (bundle.object(forInfoDictionaryKey: "ProgressaPlansURL") as? String).flatMap(URL.init(string:))
            ?? URL(string: "https://api.quantivita.bryandijkh.com")!
        self.urlSession = urlSession
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601; return encoder
    }()
    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601; return decoder
    }()

    func fetch(session: ProgressaSession) async throws -> PlanSyncResponse { try await send("GET", session: session) }

    func upload(_ changes: PlanChanges, session: ProgressaSession) async throws -> PlanSyncResponse {
        try await send("PUT", body: Self.encoder.encode(changes), session: session)
    }

    func respond(to proposalId: String, action: PlanProposalAction, changeIndexes: [Int]?, session: ProgressaSession) async throws -> PlanSyncResponse {
        let body = try JSONSerialization.data(withJSONObject: changeIndexes.map { ["changeIndexes": $0] } ?? [:])
        return try await send("POST", path: ["proposals", proposalId, action.rawValue], body: body, session: session)
    }

    private func send(_ method: String, path: [String] = [], body: Data? = nil, session: ProgressaSession) async throws -> PlanSyncResponse {
        let url = path.reduce(baseURL.appendingPathComponent("api/progressa/training-plans")) { $0.appendingPathComponent($1) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("Bearer \(session.accessToken)", forHTTPHeaderField: "authorization")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let (data, response) = try await urlSession.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ProgressaClientError.invalidResponse }
        guard 200..<300 ~= http.statusCode else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw ProgressaClientError.server(http.statusCode, message ?? "")
        }
        return try Self.decoder.decode(PlanSyncResponse.self, from: data)
    }
}

/// The plans on this phone: the last copy from the server, and the one with the user's own edits.
struct StoredPlans: Codable, Equatable {
    var base = TrainingPlanLibrary()
    var current = TrainingPlanLibrary()
    /// Plans of an upload that got no answer. The server may have them already; then the higher
    /// revision there is our own edit and not somebody else's.
    var unanswered: [TrainingPlan] = []
    var syncedAt: Date?

    var hasUnsyncedChanges: Bool { !PlanChanges(from: base, to: current).isEmpty }
}

/// One protected file per user, outside backups, like WorkoutCache.
final class TrainingPlanStore {
    private let directory: URL

    init(directory: URL? = nil) {
        self.directory = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ProgressaNative", isDirectory: true)
    }

    func load(userId: String) -> StoredPlans? {
        guard let data = try? Data(contentsOf: fileURL(userId)) else { return nil }
        return try? TrainingPlanService.decoder.decode(StoredPlans.self, from: data)
    }

    func save(_ value: StoredPlans, userId: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var protected = directory
        try? protected.setResourceValues(values)
        try TrainingPlanService.encoder.encode(value).write(to: fileURL(userId), options: [.atomic, .completeFileProtection])
    }

    func clear(userId: String) { try? FileManager.default.removeItem(at: fileURL(userId)) }

    private func fileURL(_ userId: String) -> URL {
        directory.appendingPathComponent("plans-\(userId.replacingOccurrences(of: "[^a-zA-Z0-9_-]", with: "_", options: .regularExpression)).json")
    }
}
