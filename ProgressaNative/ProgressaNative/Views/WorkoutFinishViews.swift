import SwiftUI

struct FinishTarget: Identifiable {
    let workoutId: String
    /// The moment Finish was tapped: looking at the summary does not make the workout longer.
    let end = Date()
    var id: String { workoutId }
}

/// The summary before a strength workout is finished.
struct WorkoutFinishSheet: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pgAccent) private var accent
    let target: FinishTarget
    @ObservedObject var sets: SetEntryStore
    let health: StrengthHealthSync
    @State private var outlook: StrengthHealthSync.Outlook?
    @State private var problem: String?
    @State private var saving = false
    @State private var logging = false
    @State private var sharing: Sharing?

    private enum Sharing { case feed, strava }

    var body: some View {
        switch sharing {
        case .feed: SocialPostEditor(workoutId: target.workoutId)
        case .strava: StravaShareSheet(strava: model.strava, workoutId: target.workoutId)
        case nil: form
        }
    }

    private var form: some View {
        NavigationStack {
            PGForm {
                if let workout = model.workout(id: target.workoutId) {
                    let summary = WorkoutSummary(workout: workout, endedAt: target.end, history: model.statsSets)
                    Section {
                        VStack(alignment: .leading, spacing: PGSpacing.lg) {
                            Text(workout.title).font(PGFont.title()).foregroundStyle(PGColor.ink)
                            HStack {
                                PGStat(label: "Duration", value: WorkoutTime.text(summary.seconds))
                                PGStat(label: "Volume", value: model.workoutWeightForDisplay(summary.volumeKg).formatted(.number.precision(.fractionLength(0))), unit: model.workoutWeightUnit)
                            }
                            HStack {
                                PGStat(label: "Exercises", value: "\(summary.exerciseCount)")
                                PGStat(label: "Sets", value: "\(summary.setCount)")
                            }
                        }.padding(.vertical, PGSpacing.sm)
                    }
                    if !summary.records.isEmpty {
                        Section {
                            ForEach(summary.records) { record in
                                HStack {
                                    Label(record.name, systemImage: "trophy.fill").foregroundStyle(accent.text)
                                    Spacer()
                                    Text("\(model.live.sets.rulesText(record.weightKg, model: model)) × \(record.reps)").font(PGFont.display(16)).foregroundStyle(PGColor.ink)
                                }
                            }
                        } header: { Text("Heaviest ever").pgHeader() }
                    }
                    unsaved(workout)
                    if summary.setCount == 0 {
                        Section { Label("No sets are logged in this workout.", systemImage: "exclamationmark.triangle").foregroundStyle(PGColor.warning) }
                    }
                    if let healthText, summary.setCount > 0 { Section { Label(healthText, systemImage: "heart.fill").foregroundStyle(PGColor.muted).font(PGFont.caption()) } }
                    Section {
                        if let problem { Text(problem).font(PGFont.caption()).foregroundStyle(PGColor.danger) }
                        Button { Task { await finish() } } label: {
                            HStack { if saving { ProgressView().tint(PGColor.onAccent) }; Text("Finish workout") }
                        }.buttonStyle(.pgPrimary).disabled(saving || logging)
                        if summary.setCount > 0 {
                            Button("Finish and share to Feed") { Task { await finish(share: .feed) } }
                                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(saving || logging)
                            if model.strava.isAvailable {
                                Button("Finish and share to Strava") { Task { await finish(share: .strava) } }
                                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(saving || logging)
                            }
                        }
                        Button("Keep training") { dismiss() }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(saving)
                    }.pgPlainRow()
                }
            }
            .navigationTitle("Finish workout").navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .task {
                if let start = model.workout(id: target.workoutId)?.startedAt {
                    outlook = await health.outlook(start: start, end: target.end, workoutId: target.workoutId)
                }
                // Only to compare with earlier workouts; without a connection there are simply no records.
                if model.statsSets.isEmpty, model.message == nil { await model.refreshStats(); model.message = nil }
            }
        }
    }

    @ViewBuilder private func unsaved(_ workout: ProgressaWorkout) -> some View {
        let count = sets.unsavedCount(in: workout.id)
        if count > 0 {
            Section {
                Label("\(count) entered set\(count == 1 ? " is" : "s are") not logged and will be left out.", systemImage: "exclamationmark.triangle").foregroundStyle(PGColor.warning)
                Button {
                    logging = true
                    Task { await sets.logAll(in: workout.id); logging = false }
                } label: { HStack { if logging { ProgressView() }; Text("Log \(count == 1 ? "it" : "them") now") } }
                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(logging || saving)
            }
        }
    }

    private var healthText: String? {
        switch outlook {
        case .off: return "Recorded with Apple Watch? Link it when you are done, at the top of this workout."
        case .write: return "This workout is added to Apple Health."
        case .other(let name): return "Apple Health already has “\(name)” for this time. Progressa links it and adds no second workout."
        case .notAllowed: return "Progressa may not write workouts in Apple Health. You can allow it in the Health app."
        case .watch: return "Your Apple Watch records this workout and adds it to Apple Health."
        case nil: return nil
        }
    }

    private func finish(share: Sharing? = nil) async {
        saving = true
        problem = await model.live.finish(target.workoutId, at: target.end)
        saving = false
        if problem == nil { if let share { sharing = share } else { dismiss() } }
    }
}

private extension SetEntryStore {
    func rulesText(_ kg: Double, model: ProgressaModel) -> String {
        let rules = SetFieldRules(usesPounds: model.measurementUnitSystem == .imperial)
        return "\(rules.format(rules.display(kg: kg))) \(rules.weightUnit)"
    }
}

/// Above the tab bar: the way back to a workout that is going on.
struct LiveResumeBar: View {
    static let height: CGFloat = 64
    @Environment(\.pgAccent) private var accent
    @ObservedObject var rest: RestTimer
    let workout: ProgressaWorkout?
    let onOpenWorkout: () -> Void

    var body: some View {
        if let workout, let start = workout.startedAt {
            bar(icon: rest.countdown == nil ? "dumbbell.fill" : "timer", title: workout.title,
                subtitle: rest.countdown == nil ? "In progress" : "Rest", action: onOpenWorkout) {
                if let countdown = rest.countdown { RestClock(countdown: countdown) } else { Text(start, style: .timer) }
            }
        }
    }

    private func bar(icon: String, title: String, subtitle: String, action: @escaping () -> Void, @ViewBuilder time: () -> some View) -> some View {
        Button(action: action) {
            HStack(spacing: PGSpacing.md) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(PGColor.onAccent)
                    .frame(width: 36, height: 36).background(accent.color, in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(PGFont.headline()).foregroundStyle(PGColor.ink).lineLimit(1)
                    Text(subtitle).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
                Spacer(minLength: PGSpacing.sm)
                time().font(PGFont.display(20)).monospacedDigit().foregroundStyle(PGColor.ink).multilineTextAlignment(.trailing).fixedSize()
                Image(systemName: "chevron.up").font(.system(size: 13, weight: .semibold)).foregroundStyle(PGColor.muted)
            }
            .padding(.horizontal, PGSpacing.md).frame(height: Self.height - 8)
            .background(PGColor.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(PGColor.line, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            .padding(.horizontal, PGSpacing.lg)
        }
        .buttonStyle(.plain).accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityHint("Opens the workout")
    }
}
