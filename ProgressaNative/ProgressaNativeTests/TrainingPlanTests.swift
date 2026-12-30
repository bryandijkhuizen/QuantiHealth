import XCTest
@testable import ProgressaNative

@MainActor
final class TrainingPlanTests: XCTestCase {
    private let session = ProgressaSession(accessToken: "access-a", refreshToken: "refresh", userId: "user-a", expiresAt: .distantFuture)
    private let otherSession = ProgressaSession(accessToken: "access-b", refreshToken: "refresh", userId: "user-b", expiresAt: .distantFuture)
    private let today = Calendar.current.startOfDay(for: .now)

    // MARK: Whose plans

    func testRequestsCarryOnlyTheSignInAndNoAccountId() async throws {
        PlanURLProtocol.requests = []
        PlanURLProtocol.response = (200, #"{"plans":[],"sessions":[],"templates":[],"proposals":[],"assistantMaySchedule":true}"#)
        let service = TrainingPlanService(baseURL: URL(string: "https://plans.test")!, urlSession: PlanURLProtocol.session())

        let library = try await service.fetch(session: session).library
        _ = try await service.respond(to: "p 1", action: .accept, changeIndexes: [0], session: session)

        XCTAssertTrue(library.assistantMaySchedule)
        XCTAssertEqual(PlanURLProtocol.requests.map { $0.value(forHTTPHeaderField: "authorization") }, ["Bearer access-a", "Bearer access-a"])
        XCTAssertEqual(PlanURLProtocol.requests.map { $0.url?.absoluteString }, [
            "https://plans.test/api/progressa/training-plans", "https://plans.test/api/progressa/training-plans/proposals/p%201/accept",
        ])
    }

    func testAnotherUserNeverSeesThePreviousUsersPlans() async {
        let service = FakePlanService(library(plans: [plan("A")]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        XCTAssertEqual(plans.library.plans.map(\.id), ["A"])

        plans.open(userId: "user-b")
        XCTAssertTrue(plans.library.plans.isEmpty)
        // The sign-in still belongs to user A, so nothing may be fetched for B.
        await plans.sync()
        XCTAssertTrue(plans.library.plans.isEmpty)
        XCTAssertEqual(service.fetches, 1)

        plans.open(userId: "user-a")
        XCTAssertTrue(plans.library.plans.isEmpty, "Signing out removes a copy that was fully sent")
    }

    func testAnswerForThePreviousUserIsDropped() async {
        let service = FakePlanService(library(plans: [plan("A")]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        service.beforeAnswer = { plans.open(userId: "user-b") }
        await plans.sync()
        XCTAssertTrue(plans.library.plans.isEmpty)
    }

    func testExpiredTokenIsRenewedOnce() async {
        let service = FakePlanService(library(plans: [plan("A")]))
        service.errors = [ProgressaClientError.server(401, "invalid_session")]
        let plans = makePlans(service)
        var renewals: [Bool] = []
        plans.session = { [session] refresh in renewals.append(refresh); return session }
        plans.open(userId: "user-a")
        await plans.sync()
        XCTAssertEqual(renewals, [false, true])
        XCTAssertEqual(plans.library.plans.map(\.id), ["A"])
    }

    // MARK: Sync

    func testPlansStayReadableOfflineAndEditsAreSentLater() async {
        let directory = temporaryDirectory()
        let service = FakePlanService(library(plans: [plan("A")]))
        let first = makePlans(service, directory: directory)
        first.open(userId: "user-a")
        await first.sync()

        service.errors = Array(repeating: URLError(.notConnectedToInternet), count: 10)
        let second = makePlans(service, directory: directory)
        second.open(userId: "user-a")
        await second.sync()
        XCTAssertEqual(second.syncState, .offline)
        XCTAssertEqual(second.library.plans.map(\.id), ["A"])

        second.update("A") { $0.name = "Mine" }
        await second.sync()
        XCTAssertTrue(second.hasUnsyncedChanges)

        // The app was closed in between.
        service.errors = []
        let third = makePlans(service, directory: directory)
        third.open(userId: "user-a")
        XCTAssertEqual(third.library.plans[0].name, "Mine")
        await third.sync()
        XCTAssertFalse(third.hasUnsyncedChanges)
        XCTAssertEqual(service.library.plans[0].name, "Mine")
    }

    func testOnlyChangesAreUploaded() async throws {
        let service = FakePlanService(library(plans: [plan("A"), plan("B")], sessions: [planned("S", "A", in: 1)]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        plans.update("A") { $0.name = "Mine" }
        await plans.sync()
        let upload = try XCTUnwrap(service.uploads.last)
        XCTAssertEqual(upload.plans.map(\.id), ["A"])
        XCTAssertEqual(upload.sessions, PlanChanges.Sessions())
        XCTAssertNil(upload.assistantMaySchedule)
    }

    func testNewerServerPlanWinsAndTheUserIsTold() async {
        let service = FakePlanService(library(plans: [plan("A")]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()

        service.change("A") { $0.name = "Changed elsewhere" }
        plans.update("A") { $0.name = "Mine" }
        await plans.sync()

        XCTAssertEqual(plans.library.plans[0].name, "Changed elsewhere")
        XCTAssertEqual(service.library.plans[0].name, "Changed elsewhere")
        XCTAssertFalse(plans.hasUnsyncedChanges)
        XCTAssertTrue(plans.message?.contains("Changed elsewhere") == true)
    }

    func testLostAnswerIsNotAConflictForALaterEdit() async {
        let service = FakePlanService(library(plans: [plan("A")]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()

        service.loseNextAnswer = true
        plans.update("A") { $0.name = "First" }
        await plans.sync()
        XCTAssertEqual(service.library.plans[0].name, "First")
        XCTAssertTrue(plans.hasUnsyncedChanges)

        plans.update("A") { $0.name = "Second" }
        await plans.sync()
        XCTAssertEqual(service.library.plans[0].name, "Second")
        XCTAssertEqual(plans.library.plans[0].name, "Second")
        XCTAssertNil(plans.message)
    }

    func testEditDuringARequestIsKeptAndSentAfterwards() async {
        let service = FakePlanService(library(plans: [plan("A")]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        plans.update("A") { $0.name = "First" }
        service.beforeAnswer = { plans.update("A") { $0.name = "Second" } }
        await plans.sync()
        await plans.sync()
        XCTAssertEqual(plans.library.plans[0].name, "Second")
        XCTAssertEqual(service.library.plans[0].name, "Second")
        XCTAssertNil(plans.message)
    }

    func testPlanDeletedElsewhereDoesNotComeBack() async {
        let service = FakePlanService(library(plans: [plan("A")], sessions: [planned("S", "A", in: 1)]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        service.library = library()
        plans.update("A") { $0.name = "Mine" }
        await plans.sync()
        XCTAssertTrue(plans.library.plans.isEmpty)
        XCTAssertTrue(plans.library.sessions.isEmpty)
        XCTAssertNotNil(plans.message)
    }

    func testAcceptingAProposalShowsTheServersPlan() async {
        var start = library(plans: [plan("A")])
        start.proposals = [PlanChangeProposal(id: "P", planId: "A", baseRevision: 1, descriptions: ["Rename"], createdAt: today, status: "open")]
        let service = FakePlanService(start)
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        XCTAssertNotNil(plans.library.openProposal(forPlan: "A"))
        let accepted = await plans.respond(to: "P", action: .accept)
        XCTAssertTrue(accepted)
        XCTAssertEqual(plans.library.plans[0].name, "Accepted")
        XCTAssertNil(plans.library.openProposal(forPlan: "A"))

        service.errors = Array(repeating: URLError(.notConnectedToInternet), count: 5)
        let undone = await plans.respond(to: "P", action: .undo)
        XCTAssertFalse(undone)
        XCTAssertEqual(plans.library.plans[0].name, "Accepted")
    }

    // MARK: Data

    func testClearedFieldsAreSentAsNull() throws {
        var changes = PlanChanges()
        changes.plans = [plan("A")]
        let body = try JSONSerialization.jsonObject(with: TrainingPlanService.encoder.encode(changes)) as? [String: Any]
        let sent = try XCTUnwrap((body?["plans"] as? [[String: Any]])?.first)
        XCTAssertTrue(sent["progressionNote"] is NSNull)
        let day = try XCTUnwrap((sent["days"] as? [[String: Any]])?.first)
        for key in ["runTarget", "notes", "weekday"] { XCTAssertTrue(day[key] is NSNull, key) }
        XCTAssertNil(body?["assistantMaySchedule"], "A setting the user did not touch is not sent")
    }

    func testWarningsAreShownWithoutTechnicalPrefix() {
        let proposal = PlanChangeProposal(id: "P", planId: "A", baseRevision: 1, descriptions: [], createdAt: today, status: "open",
                                          warnings: ["changes[0] (update_exercise): skipped 2 day(s) that already happened.", "Short week."])
        XCTAssertEqual(proposal.readableWarnings, ["Skipped 2 day(s) that already happened.", "Short week."])
    }

    func testReadsAPlanWithStructureAndSessionSourcesFromTheServer() throws {
        let json = #"""
        {"plans":[{"id":"R","name":"10K","type":"running","weeksCount":1,"sessionsPerWeek":1,"status":"scheduled","source":"mcp","sourceClient":"Claude","createdAt":"2026-12-01T00:00:00Z","revision":3,"startDate":"2027-01-04",
        "days":[{"id":"d","week":1,"index":1,"name":"Intervals","kind":"running","exercises":[],"weekday":"tue","runTarget":{"style":"Intervals","structure":[{"kind":"warmup","durationMin":10},{"kind":"repeat","repeat":4,"segments":[{"kind":"work","distanceKm":1,"paceMin":"4:50"},{"kind":"recovery","durationMin":2}]}]}}]}],
        "sessions":[{"id":"1","date":"2027-01-05T00:00:00Z","weekNumber":1,"source":{"plan":{"planId":"R","dayId":"d"}}},{"id":"2","date":"2027-01-06T00:00:00Z","weekNumber":1,"source":{"adHocRun":{"name":"Easy","target":{"distanceKm":5,"style":"Zone 2"}}}},{"id":"3","date":"2027-01-07T00:00:00Z","weekNumber":1,"source":{"template":{"templateId":"T"}}}],
        "templates":[],"proposals":[],"conflicts":["R"]}
        """#
        let response = try TrainingPlanService.decoder.decode(PlanSyncResponse.self, from: Data(json.utf8))
        let library = response.library
        XCTAssertTrue(library.plans[0].needsReview)
        XCTAssertEqual(library.sessions[2].source, .template(templateId: "T"))
        XCTAssertEqual(try TrainingPlanService.decoder.decode(TrainingPlanLibrary.self, from: TrainingPlanService.encoder.encode(library)), library)
    }

    // MARK: Calendar

    func testScheduleSpreadsDaysAndSkipsBusyDays() throws {
        let calendar = Calendar(identifier: .gregorian)
        let monday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 4)))
        var value = plan("A", days: 2, weeks: 2)
        let wednesday = calendar.date(byAdding: .day, value: 2, to: monday)!
        let dates = PlanScheduler.sessions(for: value, start: monday, weekdays: [0, 2], busy: { $0 == wednesday }, calendar: calendar).map { calendar.component(.day, from: $0.date) }
        XCTAssertEqual(dates, [4, 11, 13, 18])

        for index in value.days.indices { value.days[index].weekday = value.days[index].index == 1 ? "mon" : "thu" }
        let start = calendar.date(byAdding: .day, value: 1, to: monday)!
        let fixed = PlanScheduler.sessions(for: value, start: start, weekdays: [], calendar: calendar).map { calendar.component(.day, from: $0.date) }
        XCTAssertEqual(fixed, [7, 11, 14], "Monday of the first week is before the start date")
    }

    func testArchiveAndUnscheduleKeepPassedSessions() async {
        let service = FakePlanService(library(plans: [plan("A")], sessions: [planned("past", "A", in: -2), planned("next", "A", in: 2)]))
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        plans.archive(planId: "A")
        await plans.sync()
        XCTAssertEqual(service.library.sessions.map(\.id), ["past"])
        XCTAssertEqual(service.library.plans[0].status, .archived)
    }

    func testEditingADayForLaterWeeksKeepsTheirIdsAndCalendar() {
        let value = plan("A", days: 2, weeks: 3)
        var day = value.days(inWeek: 2)[0]
        day.name = "Heavy"
        let edited = value.saving(day, laterWeeks: true)
        XCTAssertEqual(edited.days.filter { $0.index == 1 }.map(\.name), ["Day 1", "Heavy", "Heavy"])
        XCTAssertEqual(edited.days.map(\.id), value.days.map(\.id))
        XCTAssertEqual(edited.resized(toWeeks: 1).days.count, 2)
        XCTAssertEqual(Set(edited.resized(toWeeks: 5).days.map(\.id)).count, 10)
    }

    // MARK: Strength only

    /// Week 1: strength, a run with steps, a mixed day, and a kind this version does not know. Week 2: strength and a ride.
    private func mixedJSON(proposals: String = "[]") -> String {
        func day(_ id: String, _ week: Int, _ index: Int, _ name: String, _ kind: String, _ rest: String) -> String {
            #"{"id":"\#(id)","week":\#(week),"index":\#(index),"name":"\#(name)","kind":"\#(kind)",\#(rest)}"#
        }
        let bench = #""exercises":[{"id":"e","order":0,"exerciseName":"Bench Press","targetSets":3,"repRangeLow":6}]"#
        let run = #""exercises":[],"weekday":"tue","notes":"Easy","runTarget":{"style":"Intervals","distanceKm":8.25,"hrMax":150,"indoor":false,"newer":{"a":[1,2.5,"x",true]},"structure":[{"kind":"repeat","repeat":4,"segments":[{"kind":"work","distanceKm":1}]}]}"#
        let days = [day("s1", 1, 0, "Push", "strength", bench), day("r1", 1, 1, "Easy run", "running", run),
                    day("m1", 1, 2, "Legs and run", "hybrid", bench + #","runTarget":{"style":"Zone 2","distanceKm":5}"#),
                    day("x1", 1, 3, "Swim", "swimming", #""exercises":[],"runTarget":{"style":"Drills"}"#),
                    day("b2", 2, 0, "Ride", "cycling", #""exercises":[],"runTarget":{"style":"Endurance","durationMin":60}"#), day("s2", 2, 1, "Push", "strength", bench)]
        let format = ISO8601DateFormatter()
        let sessions = [("s1", 1), ("r1", 2), ("m1", 3), ("x1", 4), ("b2", 8), ("s2", 9)].map { id, ahead in
            #"{"id":"on-\#(id)","date":"\#(format.string(from: Calendar.current.date(byAdding: .day, value: ahead, to: today)!))","weekNumber":1,"source":{"plan":{"planId":"H","dayId":"\#(id)"}}}"#
        } + [#"{"id":"loose","date":"2027-01-06T00:00:00Z","weekNumber":1,"source":{"adHocRun":{"name":"Easy","target":{"distanceKm":5,"style":"Zone 2"}}}}"#,
             #"{"id":"on-t","date":"2027-01-06T00:00:00Z","weekNumber":1,"source":{"template":{"templateId":"T"}}}"#]
        return #"""
        {"plans":[{"id":"H","name":"Mixed","type":"hybrid","weeksCount":2,"sessionsPerWeek":4,"status":"scheduled","source":"app","createdAt":"2026-12-01T00:00:00Z","revision":3,"days":[\#(days.joined(separator: ","))]},
        {"id":"R","name":"10K","type":"running","weeksCount":1,"sessionsPerWeek":1,"status":"draft","source":"app","createdAt":"2026-12-01T00:00:00Z","revision":1,"days":[\#(day("r", 1, 0, "Run", "running", run))]}],
        "sessions":[\#(sessions.joined(separator: ","))],
        "templates":[{"id":"T","name":"Tempo","sourceLabel":"","kind":"running","runTarget":{"style":"Tempo"},"exercises":[],"createdAt":"2026-12-01T00:00:00Z"}],
        "proposals":\#(proposals)}
        """#
    }

    private func mixedPlans(proposals: String = "[]") async throws -> (FakePlanService, PlansModel, [String: NSDictionary]) {
        let json = mixedJSON(proposals: proposals)
        let service = FakePlanService(try TrainingPlanService.decoder.decode(PlanSyncResponse.self, from: Data(json.utf8)).library)
        let plans = makePlans(service)
        plans.open(userId: "user-a")
        await plans.sync()
        return (service, plans, try days(in: json))
    }

    private func days(in json: String) throws -> [String: NSDictionary] {
        let body = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let plan = (body?["plans"] as? [[String: Any]])?.first { $0["id"] as? String == "H" }
        return Dictionary(uniqueKeysWithValues: try XCTUnwrap(plan?["days"] as? [[String: Any]]).map {
            ($0["id"] as! String, $0.filter { !($0.value is NSNull) } as NSDictionary)
        })
    }

    private func uploadedDays(_ service: FakePlanService) throws -> [String: NSDictionary] {
        try days(in: String(decoding: TrainingPlanService.encoder.encode(try XCTUnwrap(service.uploads.last)), as: UTF8.self))
    }

    func testOnlyStrengthIsShown() async throws {
        let (_, plans, _) = try await mixedPlans()
        let library = plans.library
        XCTAssertEqual(library.plans.map(\.id), ["H"], "A plan with only runs is not listed")
        XCTAssertEqual(library.plans[0].days.map(\.id), ["s1", "m1", "s2"])
        XCTAssertEqual(library.plans[0].sessionsPerWeek, 2)
        XCTAssertTrue(library.plans[0].days.allSatisfy { $0.kind == .strength && $0.runTarget == nil })
        XCTAssertEqual(library.sessions.map(\.id), ["on-s1", "on-m1", "on-s2"])
        XCTAssertTrue(library.templates.isEmpty)
        XCTAssertFalse(plans.hasUnsyncedChanges, "Hiding is not an edit")
    }

    func testEditingAStrengthDayUploadsTheRunsAndRidesUnchanged() async throws {
        let (service, plans, before) = try await mixedPlans()
        var day = try XCTUnwrap(plans.library.plans[0].days.first)
        day.name = "Heavy push"
        plans.save(day, planId: "H", laterWeeks: true)
        await plans.sync()

        let sent = try uploadedDays(service)
        XCTAssertEqual(sent["s1"]?["name"] as? String, "Heavy push")
        for id in ["r1", "m1", "x1", "b2", "s2"] { XCTAssertEqual(sent[id], before[id], id) }
        XCTAssertEqual(sent.count, 7, "Week 2 has a ride in this place, so the day is added there")
        let added = try XCTUnwrap(sent.first { before[$0.key] == nil }?.value)
        XCTAssertEqual(added["index"] as? Int, 2)
        XCTAssertEqual(service.uploads.last?.plans.first?.type.rawValue, "hybrid")
        XCTAssertEqual(service.uploads.last?.sessions, PlanChanges.Sessions())
        XCTAssertEqual(service.library.sessions.count, 8)
        XCTAssertEqual(service.library.plans.count, 2)
    }

    func testAMixedDayKeepsItsRunWhenEditedOrRemoved() async throws {
        let (service, plans, before) = try await mixedPlans()
        var day = try XCTUnwrap(plans.library.plans[0].days.first { $0.id == "m1" })
        day.exercises[0].targetSets = 5
        plans.save(day, planId: "H", laterWeeks: false)
        await plans.sync()
        var sent = try XCTUnwrap(uploadedDays(service)["m1"])
        XCTAssertEqual(sent["kind"] as? String, "hybrid")
        XCTAssertEqual(sent["runTarget"] as? NSDictionary, before["m1"]?["runTarget"] as? NSDictionary)

        plans.remove(day, planId: "H", laterWeeks: true)
        await plans.sync()
        sent = try XCTUnwrap(uploadedDays(service)["m1"])
        XCTAssertEqual(sent["runTarget"] as? NSDictionary, before["m1"]?["runTarget"] as? NSDictionary)
        XCTAssertFalse(plans.library.sessions.contains { $0.id == "on-m1" })
        XCTAssertTrue(service.library.sessions.contains { $0.id == "on-m1" })
    }

    func testMovingOneSessionLeavesTheHiddenOnesAndSchedulingTakesThemAlong() async throws {
        let (service, plans, _) = try await mixedPlans()
        let hidden = service.library.sessions.filter { $0.id != "on-s1" }
        plans.move(sessionId: "on-s1", to: Calendar.current.date(byAdding: .day, value: 5, to: today)!)
        await plans.sync()
        XCTAssertEqual(service.uploads.last?.sessions.updated.map(\.id), ["on-s1"])
        XCTAssertEqual(service.library.sessions.filter { $0.id != "on-s1" }, hidden)

        let whole = try XCTUnwrap(plans.wholePlan("H"))
        plans.schedule(planId: "H", sessions: PlanScheduler.sessions(for: whole, start: today, weekdays: Set(0..<7)))
        await plans.sync()
        XCTAssertEqual(service.library.sessions.filter { $0.planId == "H" }.count, 6)
        XCTAssertEqual(plans.library.sessions.count, 3)
        plans.unschedule(planId: "H")
        await plans.sync()
        XCTAssertEqual(service.library.sessions.map(\.id).sorted(), ["loose", "on-t"])
    }

    func testLongerPlansCopyStrengthOnly() async throws {
        let (_, plans, _) = try await mixedPlans()
        let longer = try XCTUnwrap(plans.wholePlan("H")).resized(toWeeks: 3)
        XCTAssertEqual(longer.days(inWeek: 3).map(\.kind), [.strength])
        XCTAssertEqual(longer.days.count, 7)
    }

    func testProposalsHideChangesToRuns() async throws {
        func proposal(_ id: String, _ plan: String, _ lines: String) -> String {
            #"{"id":"\#(id)","planId":"\#(plan)","baseRevision":3,"descriptions":[],"changeSummaries":\#(lines),"createdAt":"2026-12-01T00:00:00Z","status":"open"}"#
        }
        let (_, plans, _) = try await mixedPlans(proposals: "[" + [
            proposal("mixed", "H", #"["Week 1 · Push: update day","Week 1 · Easy run: update day","Week 2: remove day \"Ride\"","Week 1 · Easy run: update day\nWeek 2 · Push: update day","Week 2: add day \"Core\""]"#),
            proposal("runs", "H", #"["Week 1 · Easy run: update day"]"#), proposal("other", "R", #"["Update progression note"]"#),
        ].joined(separator: ",") + "]")
        XCTAssertEqual(plans.library.proposals.map(\.id), ["mixed"])
        XCTAssertEqual(plans.hiddenChanges(in: plans.library.proposals[0]), [1, 2])
    }

    func testProposalsUseTheKindsOfTheServer() async throws {
        func proposal(_ id: String, _ lines: String, _ kinds: String) -> String {
            #"{"id":"\#(id)","planId":"H","baseRevision":3,"descriptions":[],"changeSummaries":\#(lines),"changeKinds":\#(kinds),"createdAt":"2026-12-01T00:00:00Z","status":"open"}"#
        }
        let (_, plans, _) = try await mixedPlans(proposals: "[" + [
            proposal("mixed", #"["Week 1 · Push: update day","Week 2: add day \"Park loop\"","Move session 2027-01-04 → 2027-01-05","Week 1 · Easy run: make it a strength day","Rename plan","Week 1 · Easy run: update day"]"#,
                     #"[["strength"],["running"],["cycling"],["running","strength"],[]]"#),
            proposal("runs", #"["Week 2: add day \"Park loop\"","Week 2: add day \"Zwift\""]"#, #"[["running"],["cycling"]]"#),
        ].joined(separator: ",") + "]")
        XCTAssertEqual(plans.library.proposals.map(\.id), ["mixed"], "Nothing but runs and rides stays hidden")
        XCTAssertEqual(plans.hiddenChanges(in: plans.library.proposals[0]), [1, 2, 5], "Without kinds the text decides")
    }

    func testARunWithExercisesStaysVisibleInAProposal() {
        var day = PlanDay(id: "d", week: 1, index: 0, name: "Run and core", kind: TrainingPlanType(rawValue: "running"), exercises: [])
        let proposal = PlanChangeProposal(id: "p", planId: "A", baseRevision: 1, descriptions: [], changeSummaries: ["Week 1 · Run and core: update day"],
                                          changeKinds: [["running"]], createdAt: .now, status: "open")
        func hidden() -> Set<Int> {
            var mixed = plan("A"); mixed.days = [day]
            return TrainingPlanLibrary(plans: [mixed]).hiddenChanges(in: proposal)
        }
        XCTAssertEqual(hidden(), [0])
        day.exercises = plan("A").days[0].exercises
        XCTAssertEqual(hidden(), [])
    }

    func testPlannedRunsAreRestDaysInTheWeeklyGoals() async throws {
        let (_, plans, _) = try await mixedPlans()
        func status(_ ahead: Int, _ status: String) -> TrainingProgress.Day.Status {
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: Calendar.current.date(byAdding: .day, value: ahead, to: today)!)
            return plans.status(of: .init(date: String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!), status: status))
        }
        XCTAssertEqual(status(1, "planned"), .planned)
        XCTAssertEqual(status(2, "planned"), .rest)
        XCTAssertEqual(status(2, "done"), .done)
    }

    func testOnlyStrengthCountsAsTrainedInTheWeeklyGoals() async throws {
        let (_, plans, _) = try await mixedPlans()
        func status(_ ahead: Int, strength: Bool?, planned: String? = nil, later: Int = 0) -> TrainingProgress.Day.Status {
            let calendar = Calendar.current
            let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: ahead, to: today)!)
            let day = TrainingProgress.Day(date: String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!), status: "done", planned: planned, strengthDone: strength)
            return plans.status(of: day, now: calendar.date(byAdding: .day, value: ahead + later, to: today)!)
        }
        XCTAssertEqual(status(1, strength: true), .done)
        XCTAssertEqual(status(1, strength: nil), .done, "An older server does not say")
        XCTAssertEqual(status(1, strength: false), .rest)
        XCTAssertEqual(status(1, strength: false, planned: "Push"), .planned, "Only a run so far, strength still to do")
        XCTAssertEqual(status(1, strength: false, planned: "Push", later: 1), .missed)
        XCTAssertEqual(status(2, strength: false, planned: "Easy run", later: 1), .rest, "The planned run is not shown")
    }

    // MARK: Starting a planned session

    func testStartingAPlannedSessionCreatesANormalWorkout() async {
        let service = FakeWorkoutService()
        service.exercises = [exercise("incline", "Incline Bench Press"), exercise("bench", "bench press")]
        service.previousSets["bench"] = [ProgressaSetInput(weightKg: 40, reps: 10, isWarmup: true), ProgressaSetInput(weightKg: 80, reps: 6), ProgressaSetInput(weightKg: 82.5, reps: 5)]
        let (model, plans) = await makeModel(service, library(plans: [plan("A")], sessions: [planned("S", "A", in: 0)]))
        let before = plans.library
        let training = plans.library.training(for: plans.library.sessions[0])

        let matches = try? await model.matchExercises(training.exercises.map(\.exerciseName))
        XCTAssertEqual(matches?["Bench Press"]?.id, "bench", "Only the same name counts, not one that contains it")
        let id = await model.startPlannedWorkout(training, exercises: matches ?? [:])

        XCTAssertEqual(id, "new")
        XCTAssertEqual(model.activeWorkout?.title, "Day 1")
        XCTAssertEqual(service.addedExerciseIds, ["bench"])
        XCTAssertEqual(service.addedSetInputs.map(\.weightKg), [80, 82.5, 82.5])
        XCTAssertEqual(service.addedSetInputs.map(\.reps), [6, 6, 6])
        XCTAssertEqual(service.addedSetInputs.map(\.rir), [2, 2, 2])
        XCTAssertEqual(plans.library, before, "Starting never changes the plan")
    }

    func testStartingNeedsKnownExercisesAndNoRunningWorkout() async {
        let service = FakeWorkoutService()
        let (model, plans) = await makeModel(service, library(plans: [plan("A")], sessions: [planned("S", "A", in: 0)]))
        let training = plans.library.training(for: plans.library.sessions[0])
        let unknown = await model.startPlannedWorkout(training, exercises: [:])
        XCTAssertNil(unknown)
        model.workouts = [ProgressaWorkout(id: "busy", title: "Busy", createdAt: .now, exercises: [], startedAt: .now)]
        let second = await model.startPlannedWorkout(training, exercises: ["Bench Press": exercise("bench", "Bench Press")])
        XCTAssertNil(second)
        XCTAssertTrue(service.addedExerciseIds.isEmpty)
        XCTAssertNotNil(model.message)
    }

    func testPlanLinkOpensThePlan() async {
        let (model, _) = await makeModel(FakeWorkoutService(), library())
        model.handle(url: URL(string: "progressa://plans/abc")!)
        XCTAssertEqual(model.linkedPlan?.id, "abc")
    }

    // MARK: Helpers

    private func makePlans(_ service: FakePlanService, directory: URL? = nil) -> PlansModel {
        let plans = PlansModel(service: service, store: TrainingPlanStore(directory: directory ?? temporaryDirectory()))
        plans.session = { [session] _ in session }
        return plans
    }

    private func makeModel(_ service: FakeWorkoutService, _ library: TrainingPlanLibrary) async -> (ProgressaModel, PlansModel) {
        let plans = PlansModel(service: FakePlanService(library), store: TrainingPlanStore(directory: temporaryDirectory()))
        let model = ProgressaModel(workoutService: service, workoutCache: WorkoutCache(directory: temporaryDirectory()), plans: plans)
        model.session = session
        await plans.sync()
        return (model, plans)
    }

    private func library(plans: [TrainingPlan] = [], sessions: [ScheduledSession] = []) -> TrainingPlanLibrary {
        TrainingPlanLibrary(plans: plans, sessions: sessions)
    }

    private func plan(_ id: String, days: Int = 1, weeks: Int = 1) -> TrainingPlan {
        TrainingPlan(
            id: id, name: "Plan \(id)", type: .strength, weeksCount: weeks, sessionsPerWeek: days, status: .draft, source: .app, createdAt: today,
            days: (1...weeks).flatMap { week in (1...days).map { index in
                PlanDay(id: "\(id)-\(week)-\(index)", week: week, index: index, name: "Day \(index)", kind: .strength, runTarget: nil, notes: nil, exercises: [
                    PlannedExercise(id: "\(id)-\(week)-\(index)-e", order: 0, exerciseName: "Bench Press", targetSets: 3, repRangeLow: 6, repRangeHigh: 8, targetRIR: 2),
                ])
            } }, revision: 1
        )
    }

    private func planned(_ id: String, _ planId: String, in days: Int) -> ScheduledSession {
        ScheduledSession(id: id, date: Calendar.current.date(byAdding: .day, value: days, to: today)!, weekNumber: 1, source: .plan(planId: planId, dayId: "\(planId)-1-1"))
    }

    private func exercise(_ id: String, _ name: String) -> ProgressaExerciseLibraryItem {
        ProgressaExerciseLibraryItem(id: id, name: name, muscleGroup: nil, weightType: .standard, isBuiltin: true)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    }
}

/// Applies uploads by the server's rules: a plan only when its revision is the current one.
@MainActor
private final class FakePlanService: TrainingPlanServing {
    var library: TrainingPlanLibrary
    var errors: [Error] = []
    var uploads: [PlanChanges] = []
    var fetches = 0
    var loseNextAnswer = false
    var beforeAnswer: (() -> Void)?

    init(_ library: TrainingPlanLibrary) { self.library = library }

    func change(_ id: String, _ edit: (inout TrainingPlan) -> Void) {
        guard let index = library.plans.firstIndex(where: { $0.id == id }) else { return }
        edit(&library.plans[index])
        library.plans[index].revision = (library.plans[index].revision ?? 0) + 1
    }

    func fetch(session: ProgressaSession) async throws -> PlanSyncResponse {
        fetches += 1
        return try answer([])
    }

    func upload(_ changes: PlanChanges, session: ProgressaSession) async throws -> PlanSyncResponse {
        uploads.append(changes)
        if !errors.isEmpty { throw errors.removeFirst() }
        var conflicts: [String] = []
        for plan in changes.plans {
            guard let current = library.plan(plan.id) else {
                if plan.revision == nil { library.plans.append(plan); change(plan.id) { _ in } }
                continue
            }
            if current.revision == plan.revision { change(plan.id) { $0 = plan } }
            else if !current.hasSameContent(as: plan) { conflicts.append(plan.id) }
        }
        library.plans.removeAll { changes.deletedPlanIds.contains($0.id) }
        library.sessions.removeAll { session in
            changes.sessions.removedIds.contains(session.id) && !(session.planId.map(conflicts.contains) ?? false)
        }
        library.sessions = library.sessions.map { session in changes.sessions.updated.first { $0.id == session.id } ?? session }
        library.sessions += changes.sessions.added
        return try answer(conflicts)
    }

    func respond(to proposalId: String, action: PlanProposalAction, changeIndexes: [Int]?, session: ProgressaSession) async throws -> PlanSyncResponse {
        if !errors.isEmpty { throw errors.removeFirst() }
        if let index = library.proposals.firstIndex(where: { $0.id == proposalId }) {
            library.proposals[index].status = "accepted"
            library.proposals[index].undoAvailable = true
            change(library.proposals[index].planId) { $0.name = "Accepted" }
        }
        return try answer([])
    }

    private func answer(_ conflicts: [String]) throws -> PlanSyncResponse {
        if !errors.isEmpty { throw errors.removeFirst() }
        let result = PlanSyncResponse(plans: library.plans, sessions: library.sessions, templates: library.templates, proposals: library.proposals,
                                      conflicts: conflicts, assistantMaySchedule: library.assistantMaySchedule)
        if loseNextAnswer { loseNextAnswer = false; throw URLError(.networkConnectionLost) }
        if let beforeAnswer { self.beforeAnswer = nil; beforeAnswer() }
        return result
    }
}

private final class PlanURLProtocol: URLProtocol {
    static var requests: [URLRequest] = []
    static var response = (200, "{}")

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlanURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: Self.response.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.response.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
