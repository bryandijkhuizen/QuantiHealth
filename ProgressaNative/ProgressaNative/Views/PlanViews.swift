import SwiftUI

enum PlanRoute: Hashable {
    case plans, calendar
    case plan(String)
    case session(String)
}

extension View {
    /// The plan screens, for every tab that links to them.
    func planDestinations() -> some View {
        navigationDestination(for: PlanRoute.self) { route in
            switch route {
            case .plans: PlansView()
            case .calendar: PlanCalendarView()
            case let .plan(id): PlanDetailView(planId: id)
            case let .session(id): PlannedSessionView(sessionId: id)
            }
        }
    }
}

/// A plan opened from a link, for example the one an assistant gives after making it.
struct PlanLinkSheet: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let planId: String
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            Group {
                if loaded || plans.library.plan(planId) != nil { PlanDetailView(planId: planId) }
                else { ProgressView("Loading plan…").frame(maxWidth: .infinity, maxHeight: .infinity).pgScreen() }
            }
            .planDestinations()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
        .task { await plans.sync(); loaded = true }
    }
}

// MARK: Workouts tab

/// The next planned session and the way to all plans, above the logged workouts.
struct PlansEntrySection: View {
    @EnvironmentObject private var plans: PlansModel

    private var toReview: Int {
        plans.library.plans.filter { $0.status != .archived && ($0.needsReview || plans.library.openProposal(forPlan: $0.id) != nil) }.count
    }

    var body: some View {
        Section {
            if let next = plans.library.upcomingSessions().first {
                NavigationLink(value: PlanRoute.session(next.id)) { PlannedSessionRow(session: next, showsDate: true) }
            }
            NavigationLink(value: PlanRoute.plans) {
                HStack {
                    PGNavRow(title: "Training plans", subtitle: toReview == 0 ? "Plan your weeks ahead" : "\(toReview) waiting for your review", systemImage: "calendar")
                    Spacer(minLength: 0)
                    if toReview > 0 { PGTag("Review", accent: true) }
                }
            }
        } header: { Text("Planned").pgHeader() }
        .task(id: plans.userId) { await plans.sync() }
    }
}

struct PlannedSessionRow: View {
    @EnvironmentObject private var plans: PlansModel
    let session: ScheduledSession
    var showsDate = false

    var body: some View {
        let training = plans.library.training(for: session)
        HStack(spacing: PGSpacing.md) {
            Image(systemName: training.kind.systemImage)
                .font(.system(size: 16, weight: .semibold)).foregroundStyle(PGColor.ink)
                .frame(width: 44, height: 44)
                .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(training.title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                Text(showsDate ? "\(planDateText(session.date)) · \(training.subtitle)" : training.subtitle)
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

func planDateText(_ date: Date) -> String {
    if Calendar.current.isDateInToday(date) { return "Today" }
    if Calendar.current.isDateInTomorrow(date) { return "Tomorrow" }
    return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
}

// MARK: All plans

struct PlansView: View {
    @EnvironmentObject private var plans: PlansModel
    @State private var creating = false
    @State private var showingArchive = false

    private var active: [TrainingPlan] {
        plans.library.plans.filter { $0.status != .archived }.sorted { left, right in
            left.needsReview != right.needsReview ? left.needsReview : left.createdAt > right.createdAt
        }
    }
    private var archived: [TrainingPlan] { plans.library.plans.filter { $0.status == .archived }.sorted { $0.createdAt > $1.createdAt } }

    var body: some View {
        PGList {
            PlanSyncNotice()
            Section {
                if let next = plans.library.upcomingSessions().first {
                    NavigationLink(value: PlanRoute.session(next.id)) { PlannedSessionRow(session: next, showsDate: true) }
                }
                NavigationLink(value: PlanRoute.calendar) {
                    PGNavRow(title: "Calendar", subtitle: "See, move and add planned sessions", systemImage: "calendar")
                }
            } header: { Text("Coming up").pgHeader() }

            Section {
                if active.isEmpty {
                    VStack(alignment: .leading, spacing: PGSpacing.sm) {
                        Text("No training plans yet").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                        Text("Make a plan and put it on your calendar. You can also ask an AI assistant connected to Quantivita for one; it shows up here to review.")
                            .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        Button { creating = true } label: { Label("New plan", systemImage: "plus") }.buttonStyle(.pgPrimary).padding(.top, PGSpacing.sm)
                    }
                    .padding(.vertical, PGSpacing.sm)
                }
                ForEach(active) { plan in NavigationLink(value: PlanRoute.plan(plan.id)) { PlanRow(plan: plan) } }
            } header: { Text("My plans").pgHeader() }

            if !archived.isEmpty {
                Section {
                    DisclosureGroup("Archived (\(archived.count))", isExpanded: $showingArchive) {
                        ForEach(archived) { plan in NavigationLink(value: PlanRoute.plan(plan.id)) { PlanRow(plan: plan) } }
                    }
                }
            }

            Section {
                Toggle("Assistant may schedule reviewed plans", isOn: Binding(
                    get: { plans.library.assistantMaySchedule }, set: { plans.setAssistantMaySchedule($0) }
                ))
            } header: { Text("AI assistant").pgHeader() } footer: {
                Text("Off: an assistant always asks you first. On: it may put a plan you already reviewed on your calendar. New plans always wait for your review.")
                    .foregroundStyle(PGColor.muted)
            }
        }
        .navigationTitle("Training plans")
        .toolbar { Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel("New plan") }
        .refreshable { await plans.sync() }
        .task { await plans.sync() }
        .sheet(isPresented: $creating) { NewPlanView() }
    }
}

/// Says so when the plans on screen may be behind, or edits still have to be sent.
private struct PlanSyncNotice: View {
    @EnvironmentObject private var plans: PlansModel

    var body: some View {
        if let text {
            Label(text, systemImage: "icloud.slash").font(PGFont.caption()).foregroundStyle(PGColor.muted).pgPlainRow()
        }
    }

    private var text: String? {
        let copy = plans.stored.syncedAt.map { "Copy from \($0.formatted(date: .abbreviated, time: .shortened))." }
        let unsent = plans.hasUnsyncedChanges ? "Your changes are saved on this phone and sent later." : nil
        switch plans.syncState {
        case .offline: return (["Offline.", copy, unsent].compactMap { $0 }).joined(separator: " ")
        case let .failed(reason): return (["Plans could not be updated. \(reason)", copy, unsent].compactMap { $0 }).joined(separator: " ")
        default: return nil
        }
    }
}

private struct PlanRow: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.pgAccent) private var accent
    let plan: TrainingPlan

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: PGSpacing.sm) {
                Text(plan.name).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                Spacer(minLength: 0)
                PGTag(status, accent: plan.needsReview)
            }
            Text(planSummary(plan)).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            if let proposal = plans.library.openProposal(forPlan: plan.id) {
                Label("\(proposal.author) suggests changes", systemImage: "sparkles").font(PGFont.captionBold()).foregroundStyle(accent.text)
            }
            if plan.status != .archived, let progress = PlanProgress(plan: plan, sessions: plans.library.sessions(forPlan: plan.id)) {
                ProgressView(value: progress.fraction).tint(accent.color)
                HStack { Text(progress.range); Spacer(); Text(progress.week) }.font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
        }
        .padding(.vertical, PGSpacing.sm)
        .accessibilityElement(children: .combine)
    }

    private var status: String {
        if plan.status == .archived { return "Archived" }
        if plan.needsReview { return "New" }
        if PlanProgress(plan: plan, sessions: plans.library.sessions(forPlan: plan.id)) != nil { return "Scheduled" }
        return plan.hasIncompleteDays ? "Not finished" : "Not scheduled"
    }
}

private func planSummary(_ plan: TrainingPlan) -> String {
    "\(plan.weeksCount) week\(plan.weeksCount == 1 ? "" : "s") · \(plan.sessionsPerWeek) a week · \(plan.type.title)"
}

/// Where a plan is on the calendar; nil when nothing is planned from today on.
struct PlanProgress {
    let range: String
    let week: String
    let fraction: Double

    init?(plan: TrainingPlan, sessions: [ScheduledSession], now: Date = .now, calendar: Calendar = .current) {
        let today = calendar.startOfDay(for: now)
        guard let first = sessions.map(\.date).min(), let last = sessions.map(\.date).max(), last >= today else { return nil }
        let style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        range = "\(first.formatted(style)) – \(last.formatted(style))"
        let next = sessions.filter { $0.date >= today }.min { $0.date < $1.date }?.weekNumber ?? 1
        let current = min(max(next, 1), max(plan.weeksCount, 1))
        week = first > today ? "Starts \(planDateText(first))" : "Week \(current) of \(plan.weeksCount)"
        fraction = Double(sessions.filter { $0.date < today }.count) / Double(sessions.count)
    }
}

// MARK: One plan

struct PlanDetailView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pgAccent) private var accent
    let planId: String
    @State private var week = 1
    /// A scheduled plan opens at the week of its next session.
    @State private var openedWeek = false
    @State private var editingDay: EditedPlanDay?
    @State private var editingPlan = false
    @State private var scheduling = false
    @State private var reviewing: PlanChangeProposal?
    @State private var confirmingDelete = false
    @State private var confirmingUnschedule = false
    @State private var confirmingArchive = false

    private var plan: TrainingPlan? { plans.library.plan(planId) }

    var body: some View {
        PGList {
            if let plan { content(plan) }
            else { Text("This plan is no longer available.").foregroundStyle(PGColor.muted) }
        }
        .navigationTitle(plan?.name ?? "Plan")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let plan { menu(plan) } }
        .refreshable { await plans.sync() }
        .onAppear {
            guard !openedWeek, let next = plans.library.sessions(forPlan: planId).first(where: { $0.date >= Calendar.current.startOfDay(for: .now) }) else { return }
            openedWeek = true
            week = min(max(next.weekNumber, 1), max(plan?.weeksCount ?? 1, 1))
        }
        .onChange(of: plan?.weeksCount) { count in week = min(week, max(count ?? 1, 1)) }
        .sheet(item: $editingDay) { PlanDayEditor(planId: planId, edited: $0) }
        .sheet(isPresented: $editingPlan) { if let plan { EditPlanView(plan: plan) } }
        .sheet(isPresented: $scheduling) { if let plan { SchedulePlanView(plan: plan) } }
        .sheet(item: $reviewing) { ProposalReviewView(proposal: $0, planName: plan?.name ?? "Plan") }
        .confirmationDialog("Delete this plan?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete plan", role: .destructive) { plans.delete(planId: planId); dismiss() }
        } message: { Text("The plan and its planned sessions are deleted everywhere. Workouts you logged stay.") }
        .confirmationDialog("Take this plan off your calendar?", isPresented: $confirmingUnschedule, titleVisibility: .visible) {
            Button("Remove upcoming sessions", role: .destructive) { plans.unschedule(planId: planId) }
        } message: { Text("Sessions that already passed stay.") }
        .confirmationDialog("Archive this plan?", isPresented: $confirmingArchive, titleVisibility: .visible) {
            Button("Archive plan") { plans.archive(planId: planId) }
        } message: { Text("Its upcoming sessions leave your calendar. You can restore the plan later.") }
    }

    private func menu(_ plan: TrainingPlan) -> some View {
        Menu {
            Button { editingPlan = true } label: { Label("Edit plan", systemImage: "pencil") }
            if plan.status == .archived {
                Button { plans.restore(planId: plan.id) } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
            } else {
                Button { confirmingArchive = true } label: { Label("Archive", systemImage: "archivebox") }
            }
            Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete plan", systemImage: "trash") }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("Plan options")
    }

    @ViewBuilder private func content(_ plan: TrainingPlan) -> some View {
        Section {
            VStack(alignment: .leading, spacing: PGSpacing.xs) {
                Text(plan.name).font(PGFont.title()).foregroundStyle(PGColor.ink)
                Text(planSummary(plan)).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
        }
        .pgPlainRow()

        if plan.needsReview {
            Section {
                VStack(alignment: .leading, spacing: PGSpacing.md) {
                    Label("Made by \(plan.author)", systemImage: "sparkles").font(PGFont.headline()).foregroundStyle(accent.text)
                    Text("Check the weeks below. After you keep the plan you can put it on your calendar.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    HStack(spacing: PGSpacing.sm) {
                        Button("Keep plan") { plans.keep(planId: plan.id) }.buttonStyle(.pgPrimary)
                        Button("Delete") { confirmingDelete = true }.buttonStyle(PGSecondaryButtonStyle(role: .destructive))
                    }
                }
                .padding(.vertical, PGSpacing.sm)
            }
        }
        if let proposal = plans.library.openProposal(forPlan: plan.id) {
            let count = proposal.reviewItems.count
            Section {
                VStack(alignment: .leading, spacing: PGSpacing.md) {
                    Label("\(proposal.author) suggests \(count) change\(count == 1 ? "" : "s")", systemImage: "sparkles")
                        .font(PGFont.headline()).foregroundStyle(accent.text)
                    if let summary = proposal.summary, !summary.isEmpty { Text(summary).font(PGFont.caption()).foregroundStyle(PGColor.ink) }
                    Text("Nothing changes until you accept.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    Button("Review changes") { reviewing = proposal }.buttonStyle(.pgPrimary)
                }
                .padding(.vertical, PGSpacing.sm)
            }
        } else if let accepted = plans.library.undoableProposal(forPlan: plan.id) {
            Section {
                HStack {
                    Text("Updated with changes from \(accepted.sourceClient ?? "an AI assistant")").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    Spacer()
                    Button("Undo") { Task { _ = await plans.respond(to: accepted.id, action: .undo) } }.font(PGFont.captionBold()).buttonStyle(.borderless)
                }
            }
        }
        let replaced = (plan.replacesPlanIds ?? []).compactMap { plans.library.plan($0) }.filter { $0.status != .archived }.map(\.name)
        if !replaced.isEmpty {
            Section { note("Replaces \(replaced.joined(separator: ", "))", "When you keep or schedule this plan, the old one is archived.") }
        }
        if let names = plan.unmappedExercises, !names.isEmpty {
            Section { note("New exercises", "\(names.joined(separator: ", ")). You have not logged these before; Progressa asks which exercise to use when you start.") }
        }

        if plan.status != .archived, !plan.needsReview { scheduleSection(plan) }

        if plan.weeksCount > 1 {
            Section { WeekPicker(count: plan.weeksCount, selection: $week) }.pgPlainRow()
        }
        ForEach(plan.days(inWeek: week)) { day in
            Section { PlanDayCard(day: day) { editingDay = EditedPlanDay(day: day, isNew: false) } }
        }
        Section {
            Button { editingDay = EditedPlanDay(day: newDay(plan), isNew: true) } label: { Label("Add a day to week \(week)", systemImage: "plus") }
                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(plan.days(inWeek: week).count >= 7)
        }
        .pgPlainRow()
        if let text = plan.progressionNote, !text.isEmpty { Section { note("Progression", text) } }
    }

    private func note(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: PGSpacing.xs) {
            Text(title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
            Text(text).font(PGFont.caption()).foregroundStyle(PGColor.muted)
        }
        .padding(.vertical, PGSpacing.xs)
    }

    private func scheduleSection(_ plan: TrainingPlan) -> some View {
        let sessions = plans.library.sessions(forPlan: plan.id)
        let progress = PlanProgress(plan: plan, sessions: sessions)
        return Section {
            VStack(alignment: .leading, spacing: PGSpacing.md) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(progress == nil ? "Not on your calendar" : "On your calendar").font(PGFont.headline()).foregroundStyle(PGColor.ink)
                        Text(progress.map { "\($0.range) · \(sessions.count) session\(sessions.count == 1 ? "" : "s")" } ?? "Pick a start date to plan the sessions.")
                            .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    }
                    Spacer()
                }
                if progress == nil {
                    Button { scheduling = true } label: { Label("Schedule", systemImage: "calendar.badge.plus") }.buttonStyle(.pgPrimary)
                } else {
                    HStack(spacing: PGSpacing.sm) {
                        Button("Reschedule") { scheduling = true }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                        Button("Unschedule") { confirmingUnschedule = true }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                    }
                }
            }
            .padding(.vertical, PGSpacing.sm)
        }
    }

    private func newDay(_ plan: TrainingPlan) -> PlanDay {
        let index = (plan.days(inWeek: week).map(\.index).max() ?? 0) + 1
        return PlanDay(id: UUID().uuidString, week: week, index: index, name: "Day \(index)", kind: plan.type, runTarget: nil, notes: nil, exercises: [])
    }
}

private struct WeekPicker: View {
    let count: Int
    @Binding var selection: Int
    @Environment(\.pgAccent) private var accent

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: PGSpacing.sm) {
                ForEach(1...max(count, 1), id: \.self) { week in
                    Button("Week \(week)") { selection = week }
                        .buttonStyle(.plain)
                        .font(PGFont.captionBold())
                        .foregroundStyle(selection == week ? PGColor.onAccent : PGColor.ink)
                        .padding(.horizontal, PGSpacing.lg).frame(minHeight: PGMetrics.minTouchTarget)
                        .background(selection == week ? accent.color : PGColor.surfaceRaised, in: Capsule())
                        .accessibilityAddTraits(selection == week ? .isSelected : [])
                }
            }
        }
    }
}

private struct PlanDayCard: View {
    let day: PlanDay
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    PGSectionLabel(day.weekdayIndex.map { Calendar.planWeekdays[$0] } ?? "Day \(day.index)")
                    Text(day.name).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                    if day.isIncomplete {
                        Text(day.kind.isEndurance ? "No target yet" : "No exercises yet").font(PGFont.caption()).foregroundStyle(PGColor.warning)
                    }
                }
                Spacer()
                Button(action: onEdit) { Image(systemName: "pencil") }.buttonStyle(.pgRound).accessibilityLabel("Edit \(day.name)")
            }
            if let target = day.runTarget { RunTargetView(target: target) }
            ForEach(day.exercises.sorted { $0.order < $1.order }) { exercise in
                HStack(alignment: .firstTextBaseline) {
                    Text(exercise.exerciseName).font(PGFont.body()).foregroundStyle(PGColor.ink)
                    Spacer()
                    Text(exercise.targetLabel).font(PGFont.captionBold()).foregroundStyle(PGColor.muted)
                }
            }
            if let notes = day.notes, !notes.isEmpty { Text(notes).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
        }
        .padding(.vertical, PGSpacing.sm)
    }
}

extension Calendar {
    /// Monday first, as plans count weekdays.
    static let planWeekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
}

/// Goal, targets and steps of a planned run or ride.
struct RunTargetView: View {
    let target: RunTarget
    @Environment(\.pgAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: PGSpacing.sm) {
                if let amount = target.amount { Text(amount).font(PGFont.display(24)).foregroundStyle(PGColor.ink) }
                Text(target.style).font(PGFont.caption()).foregroundStyle(PGColor.muted)
            }
            if !details.isEmpty { Text(details.joined(separator: " · ")).font(PGFont.captionBold()).foregroundStyle(PGColor.ink) }
            if let text = target.description, !text.isEmpty { Text(text).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
            if let structure = target.structure, !structure.isEmpty {
                bar(PlanSegment.flattened(structure))
                ForEach(Array(structure.enumerated()), id: \.offset) { _, segment in
                    if segment.kind == "repeat" {
                        Text("\(segment.repeatCount ?? 1) times").font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
                        ForEach(Array((segment.segments ?? []).enumerated()), id: \.offset) { _, inner in row(inner).padding(.leading, PGSpacing.lg) }
                    } else { row(segment) }
                }
            }
        }
    }

    private var details: [String] {
        let minutes = target.distanceKm != nil ? target.durationMin.map { PlanSegment.number($0) + " min" } : nil
        return [minutes].compactMap { $0 } + target.targetLabels + [target.platform?.capitalized, target.indoor == true ? "Indoor" : nil].compactMap { $0 }
    }

    private func row(_ segment: PlanSegment) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: PGSpacing.sm) {
            Text(segment.kindLabel).font(PGFont.captionBold()).foregroundStyle(segment.kind == "work" ? accent.text : PGColor.ink)
            Text([segment.summary, segment.notes ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(PGFont.caption()).foregroundStyle(PGColor.muted)
        }
    }

    /// Widths by distance or time: work filled, recovery raised, the rest outlined.
    private func bar(_ steps: [PlanSegment]) -> some View {
        let weights = steps.map { max(0.3, $0.distanceKm ?? (($0.durationMin ?? 1) / 6)) }
        let total = weights.reduce(0, +)
        return GeometryReader { proxy in
            HStack(spacing: 2) {
                ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(step.kind == "work" ? accent.color : step.kind == "recovery" ? PGColor.surfaceRaised : .clear)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous).stroke(step.kind == "work" ? .clear : PGColor.line, lineWidth: 1))
                        .frame(width: max(1, (proxy.size.width - CGFloat(steps.count - 1) * 2) * weights[index] / total))
                }
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }
}

// MARK: Proposal

private struct ProposalReviewView: View {
    @EnvironmentObject private var plans: PlansModel
    @Environment(\.dismiss) private var dismiss
    let proposal: PlanChangeProposal
    let planName: String
    @State private var selected: Set<Int>
    @State private var working = false

    init(proposal: PlanChangeProposal, planName: String) {
        self.proposal = proposal
        self.planName = planName
        _selected = State(initialValue: Set(proposal.reviewItems.indices))
    }

    /// Without a line per change (older proposals) only accepting everything is safe.
    private var canChoose: Bool { proposal.changeSummaries != nil }
    private var acceptsAll: Bool { selected.count == proposal.reviewItems.count }

    var body: some View {
        NavigationStack {
            PGForm {
                if let summary = proposal.summary, !summary.isEmpty { Section { Text(summary) } }
                Section {
                    ForEach(Array(proposal.reviewItems.enumerated()), id: \.offset) { index, text in
                        if canChoose {
                            Toggle(text, isOn: Binding(
                                get: { selected.contains(index) }, set: { if $0 { selected.insert(index) } else { selected.remove(index) } }
                            ))
                        } else { Text(text) }
                    }
                } header: { Text(planName).pgHeader() } footer: {
                    if !proposal.readableWarnings.isEmpty { Text(proposal.readableWarnings.joined(separator: "\n")).foregroundStyle(PGColor.muted) }
                }
                Section {
                    Button(acceptsAll ? "Accept all" : "Accept \(selected.count) of \(proposal.reviewItems.count)") {
                        respond(.accept, indexes: acceptsAll ? nil : selected.sorted())
                    }
                    .buttonStyle(.pgPrimary).disabled(selected.isEmpty || working)
                    Button("Dismiss") { respond(.dismiss, indexes: nil) }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(working)
                }
                .pgPlainRow()
            }
            .navigationTitle("Review changes").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .environment(\.pgTabBarInset, 0)
    }

    private func respond(_ action: PlanProposalAction, indexes: [Int]?) {
        working = true
        Task {
            _ = await plans.respond(to: proposal.id, action: action, changeIndexes: indexes)
            dismiss()
        }
    }
}
