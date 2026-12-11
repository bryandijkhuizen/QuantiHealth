import SwiftUI
import HealthKit
import WatchKit

/// Deel C watch screens 28–33: Home (Body Battery) → Start → Active (workout running) →
/// Log set / Pause-End → Summary, all driven by WatchWorkoutManager. `screen` is simple
/// explicit-navigation state (buttons set it directly) rather than a NavigationStack —
/// matches the mockups, which are plain full-screen swaps with no back-stack concept beyond
/// a single "back" chevron on a couple of screens.
private enum WatchScreen: Equatable {
    case home, menu, start, active, logSet, controls, summary
}

struct WatchWorkoutView: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @State private var screen: WatchScreen = .home

    var body: some View {
        Group {
            switch screen {
            case .home: WatchHomeScreen(screen: $screen)
            case .menu: WatchMenuScreen(screen: $screen)
            case .start: WatchStartScreen(screen: $screen)
            case .active: WatchActiveScreen(screen: $screen)
            case .logSet: WatchLogSetScreen(screen: $screen)
            case .controls: WatchControlsScreen(screen: $screen)
            case .summary: WatchSummaryScreen(screen: $screen)
            }
        }
        .onAppear { manager.recoverIfNeeded() }
        // Covers both paths into a running workout: tapping Strength/Run here, and the
        // iPhone launching this app remotely via startWatchApp(with:) while this view was
        // still showing Home/Start from a previous cold launch.
        .onChange(of: manager.isActive) { _, isActive in
            if isActive, screen == .home || screen == .start { screen = .active }
        }
        .onChange(of: manager.justFinished) { _, justFinished in
            if justFinished { screen = .summary }
        }
        // Deel C "On iPhone" (screen 32): publishes Handoff while a workout is running, so
        // the iPhone's own Handoff banner/app-switcher icon can bring the user to it there.
        // There's no way for the watch to force the iPhone to the foreground itself — that
        // banner is the real mechanism; the Controls screen's "On iPhone" button is an
        // inert, honestly-labeled hint rather than something that triggers this directly.
        .userActivity("com.quantivita.activeWorkout", isActive: manager.isActive) { activity in
            activity.title = manager.snapshot.workoutTitle ?? "Quantivita Workout"
            activity.isEligibleForHandoff = true
        }
    }
}

/// Shared across every screen below — RDTheme's Color(hex:) lives in the iOS-only UI target,
/// so this is its own small copy rather than pulling a design-system file into the watch
/// target for one initializer.
private extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

private func watchFormat(_ value: Double) -> String {
    value.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(value))" : String(format: "%.1f", value)
}

private func watchTimeText(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    return String(format: "%02d:%02d", total / 60, total % 60)
}

// MARK: - 28. Home

private struct WatchHomeScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen
    @State private var showMindfulness = false

    // nil (snapshot not synced from the iPhone yet) must read as "no data", never as a
    // literal 0% (dec11 handoff problem 4) — the ring still draws empty, but the number
    // reads "--" instead of claiming an actual zero reading.
    private var percent: Int? { manager.snapshot.bodyBatteryPercent }

    var body: some View {
        VStack(spacing: 6) {
            Text("Quantivita")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(hex: "8B95FF"))
                .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle().stroke(Color(hex: "1F3B39"), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: CGFloat(percent ?? 0) / 100)
                    .stroke(Color(hex: "4FD1C5"), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    if let percent {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(percent)").font(.system(size: 30, weight: .heavy))
                            Text("%").font(.system(size: 15, weight: .heavy))
                        }
                    } else {
                        Text("--").font(.system(size: 30, weight: .heavy))
                    }
                    Text("BODY BATTERY").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: "A1A1AA"))
                }
            }
            .frame(width: 104, height: 104)
            HStack(spacing: 14) {
                // "No data yet" must never read as a literal 0% (dec11 handoff problem 4) —
                // matches sleepLabel's own "--" fallback right next to it, which this file
                // already got right.
                statPair(value: manager.snapshot.recoveryPercent.map { "\($0)%" } ?? "--", label: "recovery")
                statPair(value: manager.snapshot.sleepLabel ?? "--", label: "sleep")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color(hex: "A1A1AA"))
            // develop's independent fix made this button read "Resume workout" instead of
            // "Start workout" while a workout is active (dec11 handoff problem 2, watch
            // side) — part 3 (watch menu) replaces the button itself with "Menu", but the
            // same Resume/Start distinction is preserved one tap deeper: WatchMenuScreen's
            // own top button below already does `manager.isActive ? "Resume workout" :
            // "Start workout"`, so no behavior from develop's fix is lost.
            Button { screen = .menu } label: {
                HStack(spacing: 8) {
                    Image(systemName: "line.3.horizontal").font(.system(size: 13, weight: .heavy))
                    Text("Menu").font(.system(size: 15, weight: .bold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "2C2C2E"), in: RoundedRectangle(cornerRadius: 22))
            .foregroundStyle(.white)
            // §6 "In het Watch-menu een item 'Mindfulness' met dezelfde snelstarts" — Home
            // has no real menu list elsewhere in this app, so this is the smallest faithful
            // reading: a second entry point next to "Start workout", not a new menu screen.
            Button { showMindfulness = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "figure.mind.and.body").font(.system(size: 11))
                    Text("Mindfulness").font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 38)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "1F3B39"), in: RoundedRectangle(cornerRadius: 19))
            .foregroundStyle(Color(hex: "4FD1C5"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .fullScreenCover(isPresented: $showMindfulness) {
            WatchMindView(isPresented: $showMindfulness)
                .environmentObject(QuantivitaWatchDelegate.mindManager)
        }
    }

    private func statPair(value: String, label: String) -> some View {
        (Text(value).foregroundStyle(.white).fontWeight(.bold) + Text(" " + label))
    }
}

// MARK: - 28b. Menu

/// Dec 11 handoff part 3 — replaces Home's direct "Start workout" with a menu: Start/Resume
/// at top, then the settings shared with the iPhone's You › Apple Watch screen.
private struct WatchMenuScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @EnvironmentObject private var settingsStore: WatchAppSettingsStore
    @Binding var screen: WatchScreen

    var body: some View {
        // NavigationLink below needs a NavigationStack to push into — the app's own
        // screen-to-screen navigation (Home ↔ Menu ↔ Start...) stays the explicit-state
        // pattern WatchWorkoutView uses everywhere else; this stack only hosts the Menu's own
        // settings drill-down, matching the mockup's chevron rows.
        NavigationStack {
            menuContent
        }
    }

    private var menuContent: some View {
        ScrollView {
            VStack(spacing: 6) {
                Button { screen = .home } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Menu").font(.system(size: 14, weight: .bold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color(hex: "8B95FF"))
                .frame(maxWidth: .infinity, alignment: .leading)

                Button { screen = manager.isActive ? .active : .start } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle().fill(.white.opacity(0.2))
                            Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(.white)
                        }
                        .frame(width: 28, height: 28)
                        Text(manager.isActive ? "Resume workout" : "Start workout")
                            .font(.system(size: 15, weight: .heavy))
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 52)
                }
                .buttonStyle(.plain)
                .background(Color(hex: "3F4FD1"), in: RoundedRectangle(cornerRadius: 18))
                .foregroundStyle(.white)

                Text("SETTINGS")
                    .font(.system(size: 11, weight: .bold)).foregroundStyle(Color(hex: "A1A1AA"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4).padding(.leading, 4)

                NavigationLink { WatchWeightUnitScreen() } label: {
                    settingsRow(title: "Weight unit", value: settingsStore.settings.weightUnit.title)
                }
                .buttonStyle(.plain)
                NavigationLink { WatchCrownStepScreen() } label: {
                    settingsRow(title: "Crown step", value: crownStepSummary)
                }
                .buttonStyle(.plain)
                NavigationLink { WatchRestTimerScreen() } label: {
                    settingsRow(title: "Rest timer", value: restTimerSummary)
                }
                .buttonStyle(.plain)
                toggleRow(title: "Haptics", isOn: Binding(
                    get: { settingsStore.settings.hapticsEnabled },
                    set: { value in settingsStore.update { $0.hapticsEnabled = value } }
                ))
                toggleRow(title: "Auto-start rest", subtitle: "After Save set", isOn: Binding(
                    get: { settingsStore.settings.autoStartRestAfterSaveSet },
                    set: { value in settingsStore.update { $0.autoStartRestAfterSaveSet = value } }
                ))
                Button { settingsStore.syncNow() } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Sync with iPhone").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            Text(syncStatusLabel).font(.system(size: 12)).foregroundStyle(Color(hex: "30D158"))
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 48)
                }
                .buttonStyle(.plain)
                .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 16))
            }
            .padding(10)
        }
        .background(Color.black)
    }

    private var crownStepSummary: String {
        let kgStep = watchFormat(settingsStore.settings.crownStepKg)
        let repsStep = watchFormat(settingsStore.settings.crownStepReps)
        return "\(kgStep) kg · \(repsStep) rep\(settingsStore.settings.crownStepReps == 1 ? "" : "s")"
    }

    private var restTimerSummary: String {
        "\(watchTimeText(settingsStore.settings.restTimerSeconds)) · \(settingsStore.settings.restTimerHapticEnabled ? "haptic alert" : "no alert")"
    }

    private var syncStatusLabel: String {
        guard let lastSyncedAt = settingsStore.lastSyncedAt else { return "Tap to sync now" }
        let seconds = max(0, Int(Date().timeIntervalSince(lastSyncedAt)))
        if seconds < 60 { return "Synced just now" }
        return "Synced \(seconds / 60) min ago"
    }

    private func settingsRow(title: String, value: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                Text(value).font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA"))
            }
            Spacer()
            Image(systemName: "chevron.right").font(.system(size: 14)).foregroundStyle(Color(hex: "636366"))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 16))
    }

    private func toggleRow(title: String, subtitle: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA")) }
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden().tint(Color(hex: "30D158"))
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct WatchWeightUnitScreen: View {
    @EnvironmentObject private var settingsStore: WatchAppSettingsStore

    var body: some View {
        List {
            ForEach(WatchWeightUnit.allCases) { unit in
                HStack {
                    Text(unit.title).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    if settingsStore.settings.weightUnit == unit {
                        Image(systemName: "checkmark").foregroundStyle(Color(hex: "30D158"))
                    }
                }
                // A plain Button nested inside a watchOS List row didn't reliably receive
                // taps (the List's own row-selection handling seems to intercept it) —
                // onTapGesture on the row's content directly does.
                .contentShape(Rectangle())
                .onTapGesture { settingsStore.update { $0.weightUnit = unit } }
            }
        }
        .navigationTitle("Weight unit")
    }
}

private struct WatchCrownStepScreen: View {
    @EnvironmentObject private var settingsStore: WatchAppSettingsStore

    var body: some View {
        List {
            Stepper(value: Binding(
                get: { settingsStore.settings.crownStepKg },
                set: { value in settingsStore.update { $0.crownStepKg = max(0.5, value) } }
            ), in: 0.5...25, step: 0.5) {
                VStack(alignment: .leading) {
                    Text("Weight step").font(.system(size: 13, weight: .semibold))
                    Text("\(watchFormat(settingsStore.settings.crownStepKg)) kg").font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA"))
                }
            }
            Stepper(value: Binding(
                get: { settingsStore.settings.crownStepReps },
                set: { value in settingsStore.update { $0.crownStepReps = max(1, value) } }
            ), in: 1...5, step: 1) {
                VStack(alignment: .leading) {
                    Text("Reps step").font(.system(size: 13, weight: .semibold))
                    Text("\(watchFormat(settingsStore.settings.crownStepReps)) rep\(settingsStore.settings.crownStepReps == 1 ? "" : "s")").font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA"))
                }
            }
        }
        .navigationTitle("Crown step")
    }
}

private struct WatchRestTimerScreen: View {
    @EnvironmentObject private var settingsStore: WatchAppSettingsStore

    var body: some View {
        List {
            Stepper(value: Binding(
                get: { settingsStore.settings.restTimerSeconds },
                set: { value in settingsStore.update { $0.restTimerSeconds = max(15, value) } }
            ), in: 15...300, step: 15) {
                VStack(alignment: .leading) {
                    Text("Duration").font(.system(size: 13, weight: .semibold))
                    Text(watchTimeText(settingsStore.settings.restTimerSeconds)).font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA"))
                }
            }
            Toggle(isOn: Binding(
                get: { settingsStore.settings.restTimerHapticEnabled },
                set: { value in settingsStore.update { $0.restTimerHapticEnabled = value } }
            )) {
                Text("Haptic alert").font(.system(size: 13, weight: .semibold))
            }
            .tint(Color(hex: "30D158"))
        }
        .navigationTitle("Rest timer")
    }
}

// MARK: - 29. Start

private struct WatchStartScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen
    // Set while waiting for the iPhone to create the linked Progressa workout (see
    // WatchStartWorkoutRequest) — nil once the manager actually goes active (either from
    // that reply's remote wake, or this screen's own timeout fallback below).
    @State private var pendingActivity: HKWorkoutActivityType?

    var body: some View {
        Group {
            if let pendingActivity {
                waiting
                    .task(id: pendingActivity) { await fallBackIfUnanswered(pendingActivity) }
            } else {
                options
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .onChange(of: manager.isActive) { _, isActive in
            if isActive { pendingActivity = nil }
        }
    }

    private var waiting: some View {
        VStack(spacing: 8) {
            ProgressView().tint(.white)
            Text("Starting on iPhone…").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
        }
    }

    private var options: some View {
        VStack(spacing: 6) {
            Button { screen = .home } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .bold))
                    Text("Start").font(.system(size: 14, weight: .bold))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(hex: "8B95FF"))
            .frame(maxWidth: .infinity, alignment: .leading)

            // "PLANNED TODAY" (the plan day scheduled for today) is left out here: nothing
            // in the iPhone app resolves "today's planned workout" yet either — Training
            // Today's own "From sequence" quick action is still disabled, "Coming soon". So
            // this only offers the two options that map to something that already exists.
            startOption(title: "Strength", subtitle: "Empty workout", tint: Color(hex: "8B95FF"), systemImage: "dumbbell.fill") {
                requestStart(title: "Strength", activityType: .traditionalStrengthTraining)
            }
            startOption(title: "Run", subtitle: "Outdoor", tint: Color(hex: "4FD1C5"), systemImage: "figure.run") {
                requestStart(title: "Run", activityType: .running)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
    }

    private func startOption(title: String, subtitle: String, tint: Color, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 15, weight: .bold))
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA"))
                }
                Spacer()
                Image(systemName: systemImage).foregroundStyle(tint)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
        .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 18))
    }

    /// Asks the iPhone to create a real Quantivita workout and start this session with its
    /// id (see WatchStartWorkoutRequest) rather than starting locally right away — a
    /// watch-only session would record a plain Apple Health workout with no Quantivita
    /// training-log entry behind it.
    private func requestStart(title: String, activityType: HKWorkoutActivityType) {
        pendingActivity = activityType
        WorkoutLinkMessenger.shared.sendEvent(WatchStartWorkoutRequest(title: title, activityTypeRaw: activityType.rawValue).asEventPayload)
    }

    /// If the iPhone never answers (unreachable, not running, or the user hasn't got it on
    /// them) this falls back to the watch's own local-only session after a short wait,
    /// rather than leaving "Starting on iPhone…" up forever — degrades to recording a plain
    /// Apple Health workout with no linked Quantivita entry, same as before this request
    /// round-trip existed.
    private func fallBackIfUnanswered(_ activityType: HKWorkoutActivityType) async {
        try? await Task.sleep(nanoseconds: 8_000_000_000)
        guard !manager.isActive, pendingActivity == activityType else { return }
        manager.start(activityType: activityType, externalId: UUID().uuidString)
        pendingActivity = nil
    }
}

// MARK: - 30. Workout running

private struct WatchActiveScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen

    private var setProgressLabel: String {
        guard let number = manager.snapshot.setNumber, let total = manager.snapshot.setTotal else { return "No sets yet" }
        var text = "Set \(number) of \(total)"
        if let last = manager.snapshot.lastSetLabel { text += " · last \(last)" }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(manager.snapshot.workoutTitle ?? "Workout")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color(hex: "8B95FF"))
                Spacer()
                Text("● REC").font(.system(size: 12, weight: .bold)).foregroundStyle(Color(hex: "A1A1AA"))
            }
            Text(watchTimeText(manager.elapsedSeconds))
                .font(.system(size: 36, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color(hex: "FFD60A"))
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill").foregroundStyle(Color(hex: "FF453A")).font(.system(size: 12))
                    Text(manager.heartRateBpm.map { "\(Int($0))" } ?? "--")
                    Text("BPM").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: "A1A1AA"))
                }
                HStack(spacing: 2) {
                    Text("\(Int(manager.activeEnergyKcal))")
                    Text("KCAL").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: "A1A1AA"))
                }
            }
            .font(.system(size: 18, weight: .bold))
            .foregroundStyle(.white)
            if let error = manager.lastError {
                Text(error).font(.system(size: 10)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(manager.snapshot.exerciseName ?? "No exercise yet")
                    .font(.system(size: 13, weight: .bold)).lineLimit(1)
                Text(setProgressLabel).font(.system(size: 12)).foregroundStyle(Color(hex: "A1A1AA"))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white)
            .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 14))
            Button { screen = .logSet } label: {
                Text("Log set").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).frame(height: 40)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "3F4FD1"), in: RoundedRectangle(cornerRadius: 20))
            .foregroundStyle(.white)
            .disabled(manager.snapshot.exerciseId == nil)
            // Stands in for the mockup's page-indicator dots (left → Pause/End, right →
            // watchOS's own Now Playing glance) — a true horizontal TabView page needs a
            // real device to confirm it doesn't fight the system's own paging, so this is a
            // plain tap instead for now; see the Deel C report.
            Button { screen = .controls } label: {
                HStack(spacing: 4) {
                    dot(filled: false)
                    dot(filled: true)
                    dot(filled: false)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func dot(filled: Bool) -> some View {
        Circle().fill(filled ? Color.white : Color(hex: "48484A")).frame(width: 5, height: 5)
    }
}

// MARK: - 31. Log set

private struct WatchLogSetScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @EnvironmentObject private var settingsStore: WatchAppSettingsStore
    @Binding var screen: WatchScreen

    private enum Field { case kg, reps, rir }

    @State private var selectedField: Field = .kg
    @State private var kg: Double = 0
    @State private var reps: Double = 0
    @State private var rir: Double = 0
    @State private var hasSeeded = false

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Button { screen = .active } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .bold))
                        Text("Set \(manager.snapshot.setNumber ?? 1)").font(.system(size: 13, weight: .bold))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                Spacer()
                Text(manager.snapshot.exerciseName ?? "")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: "A1A1AA")).lineLimit(1)
            }
            HStack(spacing: 6) {
                fieldButton(.kg, label: settingsStore.settings.weightUnit.title.uppercased(), value: watchFormat(settingsStore.settings.weightUnit.displayValue(fromKg: kg)))
                fieldButton(.reps, label: "REPS", value: "\(Int(reps))")
                fieldButton(.rir, label: "RIR", value: watchFormat(rir))
            }
            HStack(spacing: 6) {
                Image(systemName: "digitalcrown.horizontal.press.fill").font(.system(size: 11))
                Text("Turn the Crown · \(stepLabel)")
            }
            .font(.system(size: 11)).foregroundStyle(Color(hex: "A1A1AA"))
            Text(lastTimeLabel).font(.system(size: 11)).foregroundStyle(Color(hex: "A1A1AA")).multilineTextAlignment(.center)
            Spacer(minLength: 0)
            Button(action: saveSet) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                    Text("Save set").font(.system(size: 15, weight: .heavy))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "30D158"), in: RoundedRectangle(cornerRadius: 22))
            .foregroundStyle(Color(hex: "00210B"))
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .focusable(true)
        .digitalCrownRotation(crownBinding, from: crownRange.lowerBound, through: crownRange.upperBound, by: crownStep, sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
        .onAppear(perform: seedIfNeeded)
    }

    private func fieldButton(_ field: Field, label: String, value: String) -> some View {
        Button { selectedField = field } label: {
            VStack(spacing: 2) {
                Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: "A1A1AA"))
                Text(value).font(.system(size: 26, weight: .heavy)).monospacedDigit().foregroundStyle(.white)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .frame(height: 72)
        .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 14))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(selectedField == field ? Color(hex: "30D158") : .clear, lineWidth: 2)
        )
    }

    private var crownBinding: Binding<Double> {
        switch selectedField {
        case .kg: return $kg
        case .reps: return $reps
        case .rir: return $rir
        }
    }

    // The step (and this field's own kg state) always operates in true kg — Menu › Crown
    // step only configures a single kg-step (no separate lb-step setting), and the per-
    // exercise override (e.g. 1 kg for dumbbells) would need exercise-level settings storage
    // the API doesn't have yet. RIR's step stays fixed per the mockup (not a Crown step row).
    private var crownStep: Double {
        switch selectedField {
        case .kg: return settingsStore.settings.crownStepKg
        case .reps: return settingsStore.settings.crownStepReps
        case .rir: return 0.5
        }
    }

    private var crownRange: ClosedRange<Double> {
        switch selectedField {
        case .kg: return 0...500
        case .reps: return 0...100
        case .rir: return 0...10
        }
    }

    private var stepLabel: String {
        switch selectedField {
        case .kg: return "\(watchFormat(settingsStore.settings.crownStepKg)) kg steps"
        case .reps: return "\(watchFormat(settingsStore.settings.crownStepReps)) rep steps"
        case .rir: return "0.5 steps"
        }
    }

    private var lastTimeLabel: String {
        guard let label = manager.snapshot.lastSetLabel else { return "No previous set" }
        return "Last time \(label)"
    }

    /// Pre-fills from the previous set of this same exercise (what the snapshot's
    /// lastSetLabel already carries), falling back to leaving the fields at zero when
    /// there's no history for it yet. Runs once per screen appearance, not on every
    /// snapshot update, so turning the Crown doesn't get fought by a later push.
    private func seedIfNeeded() {
        guard !hasSeeded else { return }
        hasSeeded = true
        guard let label = manager.snapshot.lastSetLabel else { return }
        let parts = label.split(separator: "×").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2, let weight = Double(parts[0]), let repsValue = Double(parts[1]) else { return }
        kg = weight
        reps = repsValue
    }

    private func saveSet() {
        guard let workoutId = manager.currentWorkoutId, let exerciseId = manager.snapshot.exerciseId else { return }
        let event = WatchLoggedSetEvent(
            clientId: UUID(), workoutId: workoutId, exerciseId: exerciseId,
            weightKg: kg, reps: Int(reps), rir: rir > 0 ? rir : nil
        )
        WorkoutLinkMessenger.shared.sendEvent(event.asEventPayload)
        manager.setsLoggedThisWorkout += 1
        if settingsStore.settings.hapticsEnabled { WKInterfaceDevice.current().play(.success) }
        if settingsStore.settings.autoStartRestAfterSaveSet {
            WorkoutLinkMessenger.shared.sendEvent(WatchStartRestEvent(seconds: settingsStore.settings.restTimerSeconds).asEventPayload)
        }
        hasSeeded = false
        screen = .active
    }
}

// MARK: - 32. Pause/End

private struct WatchControlsScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen
    @State private var ending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(watchTimeText(manager.elapsedSeconds))
                .font(.system(size: 13, weight: .bold)).monospacedDigit()
                .foregroundStyle(Color(hex: "FFD60A"))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                controlButton(title: "End", background: Color(hex: "3A1210"), icon: "xmark", iconColor: Color(hex: "FF453A")) {
                    guard !ending else { return }
                    ending = true
                    Task {
                        await manager.finish(metadata: manager.defaultMetadata())
                        ending = false
                    }
                }
                controlButton(
                    title: manager.runningState == .paused ? "Resume" : "Pause",
                    background: Color(hex: "3A3208"),
                    icon: manager.runningState == .paused ? "play.fill" : "pause.fill",
                    iconColor: Color(hex: "FFD60A")
                ) {
                    manager.runningState == .paused ? manager.resume() : manager.pause()
                }
                controlButton(title: "Next exercise", background: Color(hex: "1F2357"), icon: "arrow.right", iconColor: Color(hex: "8B95FF")) {
                    guard let workoutId = manager.currentWorkoutId else { return }
                    WorkoutLinkMessenger.shared.sendEvent(WatchNextExerciseEvent(workoutId: workoutId).asEventPayload)
                    screen = .active
                }
                // Handoff itself (WatchWorkoutView's .userActivity + the iPhone's
                // .onContinueUserActivity) is what actually gets the user there, via the
                // system's own banner/app-switcher icon — nothing on the watch can force
                // the iPhone to the foreground directly, so this stays an inert tap.
                controlButton(title: "On iPhone", background: Color(hex: "1C1C1E"), icon: "iphone", iconColor: .white) {}
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func controlButton(title: String, background: Color, icon: String, iconColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(background).frame(width: 64, height: 64)
                    Image(systemName: icon).foregroundStyle(iconColor).font(.system(size: 20, weight: .bold))
                }
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 33. Summary

private struct WatchSummaryScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                Text("Workout saved").font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(Color(hex: "30D158"))
            Text(manager.snapshot.workoutTitle ?? "Workout")
                .font(.system(size: 18, weight: .heavy)).foregroundStyle(.white)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                statTile("TIME", watchTimeText(manager.elapsedSeconds), color: Color(hex: "FFD60A"))
                // Most recent live reading, not a true session average — the HealthKit
                // builder's own average needs the still-live statistics snapshot this
                // manager doesn't keep past finish(); same approximation the previous
                // single-screen summary already used.
                statTile("AVG HR", manager.heartRateBpm.map { "\(Int($0))" } ?? "--", color: .white)
                statTile("KCAL", "\(Int(manager.activeEnergyKcal))", color: .white)
                statTile("SETS", "\(manager.setsLoggedThisWorkout)", color: .white)
            }
            Text("Saved to Apple Health and Quantivita. Details on your iPhone.")
                .font(.system(size: 11)).foregroundStyle(Color(hex: "A1A1AA"))
            Spacer(minLength: 0)
            Button {
                manager.dismissSummary()
                screen = .home
            } label: {
                Text("Done").font(.system(size: 15, weight: .bold)).frame(maxWidth: .infinity).frame(height: 40)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "1C1C1E"), in: RoundedRectangle(cornerRadius: 20))
            .foregroundStyle(.white)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
    }

    private func statTile(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: "A1A1AA"))
            Text(value).font(.system(size: 18, weight: .heavy)).foregroundStyle(color).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    WatchWorkoutView().environmentObject(WatchWorkoutManager())
}
