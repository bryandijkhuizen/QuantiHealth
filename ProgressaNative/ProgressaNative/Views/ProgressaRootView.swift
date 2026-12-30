import AuthenticationServices
import Combine
import CryptoKit
import Security
import SwiftUI

struct ProgressaRootView: View {
    @EnvironmentObject private var model: ProgressaModel
    /// Who agreed while this screen was open; earlier answers are in the store.
    @State private var agreedUserId: String?

    private var needsConsent: Bool {
        guard let userId = model.session?.userId, agreedUserId != userId else { return false }
        #if DEBUG
        if LiveWorkoutPreview.isActive { return ProcessInfo.processInfo.arguments.contains("--consent") }
        #endif
        return !LegalConsentStore().isGiven(by: userId)
    }

    static var isWorkoutPreview: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--workout-preview")
        #else
        false
        #endif
    }

    var body: some View {
        Group {
            if Self.isWorkoutPreview {
                NavigationStack { ProgressaWorkoutsView() }
            } else if model.isRecoveringPassword { ProgressaResetPasswordView() }
            else if model.session == nil { ProgressaLoginView() }
            else if needsConsent {
                ProgressaConsentView {
                    guard let userId = model.session?.userId else { return }
                    LegalConsentStore().give(by: userId)
                    agreedUserId = userId
                } onSignOut: { model.signOut() }
            } else {
                switch model.profileState {
                case .loading:
                    VStack(spacing: PGSpacing.lg) {
                        PGLogoMark(size: 64)
                        ProgressView("Loading your profile…").foregroundStyle(PGColor.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PGColor.background.ignoresSafeArea())
                case .required:
                    ProgressaOnboardingView()
                case .complete:
                    ProgressaTabs()
                case .failed:
                    VStack(spacing: PGSpacing.lg) {
                        Image(systemName: "person.crop.circle.badge.exclamationmark").font(.system(size: 54)).foregroundStyle(PGColor.muted)
                        Text("Profile unavailable").font(PGFont.title()).foregroundStyle(PGColor.ink)
                        Text("Progressa could not verify your profile. Your session is still safe on this device.")
                            .font(PGFont.body()).multilineTextAlignment(.center).foregroundStyle(PGColor.muted)
                        Button("Try again") { Task { await model.loadProfile() } }.buttonStyle(.pgPrimary)
                        Button("Sign out", role: .destructive) { model.signOut() }
                            .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
                    }
                    .padding(PGSpacing.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PGColor.background.ignoresSafeArea())
                }
            }
        }
        .whatsNewSheet(appName: "Progressa", isEligible: model.session != nil && model.profileState == .complete && !needsConsent && !Self.isWorkoutPreview, isReturningUser: model.launchedWithSavedSession)
        .sheet(item: $model.pendingConnect) { _ in QuantivitaConsentView() }
        .alert("Progressa", isPresented: Binding(
            get: { model.message != nil && model.pendingConnect == nil }, set: { if !$0 { model.message = nil } }
        )) { Button("OK") { model.message = nil } } message: { Text(model.message ?? "") }
    }
}

private struct ProgressaLoginView: View {
    @EnvironmentObject private var model: ProgressaModel
    @State private var email = ""
    @State private var password = ""
    @State private var appleNonce = ""
    @State private var showingRegistration = false
    @State private var showingReset = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PGSpacing.xxl) {
                    PGLogo().padding(.top, PGSpacing.xxl)
                    VStack(alignment: .leading, spacing: PGSpacing.sm) {
                        Text("Welcome back").font(PGFont.title()).foregroundStyle(PGColor.ink)
                        Text("Sign in with your email and password, or continue with Apple.")
                            .font(PGFont.body()).foregroundStyle(PGColor.muted)
                    }
                    VStack(alignment: .leading, spacing: PGSpacing.md) {
                        PGFieldLabel("Email")
                        TextField("Email address", text: $email)
                            .textContentType(.emailAddress).keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .pgInput()
                        PGFieldLabel("Password")
                        SecureField("Password", text: $password).textContentType(.password).pgInput()
                        Button("Forgot password?") { showingReset = true }
                            .font(PGFont.captionBold()).frame(minHeight: 44)
                    }
                    VStack(spacing: PGSpacing.md) {
                        Button {
                            Task { await model.signIn(email: email, password: password) }
                        } label: {
                            HStack { if model.isLoading { ProgressView().tint(PGColor.onAccent) }; Text("Sign in") }
                        }
                        .buttonStyle(.pgPrimary)
                        .disabled(email.isEmpty || password.isEmpty || model.isLoading)
                        SignInWithAppleButton(.signIn) { request in
                            let nonce = randomNonce()
                            appleNonce = nonce
                            request.requestedScopes = [.fullName, .email]
                            request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
                        } onCompletion: { result in
                            switch result {
                            case let .success(authorization):
                                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                                      let tokenData = credential.identityToken,
                                      let token = String(data: tokenData, encoding: .utf8),
                                      !appleNonce.isEmpty else {
                                    model.appleSignInFailed(ProgressaClientError.invalidResponse)
                                    return
                                }
                                let name = credential.fullName.map { PersonNameComponentsFormatter().string(from: $0) }
                                Task { await model.signInWithApple(idToken: token, nonce: appleNonce, fullName: name) }
                            case let .failure(error):
                                model.appleSignInFailed(error)
                            }
                        }
                        .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
                        .frame(height: PGMetrics.primaryButtonHeight)
                        .clipShape(RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
                        Button("Create an account") { showingRegistration = true }
                            .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                        ProgressaLegalNote()
                    }
                }
                .padding(.horizontal, PGSpacing.xl)
                .padding(.bottom, PGSpacing.xxl)
            }
            .pgScreen()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showingRegistration) { ProgressaRegistrationView(email: email) }
            .sheet(isPresented: $showingReset) { ProgressaRequestResetView(email: email) }
        }
    }

    @Environment(\.colorScheme) private var colorScheme

    private func randomNonce() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return UUID().uuidString }
        return Data(bytes).base64EncodedString().replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "=", with: "")
    }
}

/// Sheet scaffold for the auth flows: large title, intro, content, primary action at the bottom.
private struct PGAuthSheet<Content: View>: View {
    let title: String
    let intro: String
    var closeTitle = "Close"
    let onClose: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: PGSpacing.xl) {
                    VStack(alignment: .leading, spacing: PGSpacing.sm) {
                        Text(title).font(PGFont.largeTitle()).foregroundStyle(PGColor.ink)
                        Text(intro).font(PGFont.body()).foregroundStyle(PGColor.muted)
                    }
                    content
                }
                .padding(.horizontal, PGSpacing.xl).padding(.vertical, PGSpacing.lg)
            }
            .pgScreen()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(closeTitle, action: onClose) } }
        }
    }
}

private struct ProgressaRegistrationView: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    @State var email: String
    @State private var password = ""
    @State private var confirmation = ""

    var body: some View {
        PGAuthSheet(title: "Create account", intro: "After this we email you a link to confirm your address.", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: PGSpacing.md) {
                PGFieldLabel("Email")
                TextField("Email address", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().pgInput()
                PGFieldLabel("Password")
                SecureField("Password", text: $password).textContentType(.newPassword).pgInput()
                PGFieldLabel("Repeat password")
                SecureField("Repeat password", text: $confirmation).textContentType(.newPassword).pgInput()
            }
            Button("Create account") { Task { await model.signUp(email: email, password: password, confirmation: confirmation) } }
                .buttonStyle(.pgPrimary).disabled(model.isLoading)
            Button("I already have an account") { dismiss() }
                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            ProgressaLegalNote()
        }
    }
}

private struct ProgressaRequestResetView: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    @State var email: String

    var body: some View {
        PGAuthSheet(title: "Reset password", intro: "We email you a reset link. Open it on this phone to continue here.", onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: PGSpacing.md) {
                PGFieldLabel("Email")
                TextField("Email address", text: $email).textContentType(.emailAddress).keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().pgInput()
            }
            Button("Send reset link") { Task { await model.requestPasswordReset(email: email) } }
                .buttonStyle(.pgPrimary).disabled(model.isLoading)
        }
    }
}

private struct ProgressaResetPasswordView: View {
    @EnvironmentObject private var model: ProgressaModel
    @State private var password = ""
    @State private var confirmation = ""

    var body: some View {
        PGAuthSheet(
            title: "Reset password", intro: "Choose a new password.", closeTitle: "Back to sign in",
            onClose: { model.isRecoveringPassword = false; model.signOut() }
        ) {
            VStack(alignment: .leading, spacing: PGSpacing.md) {
                PGFieldLabel("New password")
                SecureField("New password", text: $password).textContentType(.newPassword).pgInput()
                PGFieldLabel("Repeat new password")
                SecureField("Repeat new password", text: $confirmation).textContentType(.newPassword).pgInput()
            }
            Button("Save password") { Task { _ = await model.updateRecoveredPassword(password, confirmation: confirmation) } }
                .buttonStyle(.pgPrimary).disabled(model.isLoading)
            Text("Link expired? Request a new one from the sign-in screen.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
        }
    }
}

private struct ProgressaTabs: View {
    @EnvironmentObject private var model: ProgressaModel
    @State private var selection = 0
    @State private var keyboardVisible = false
    @State private var isRecording = false
    @State private var showingRecorder = false
    @State private var isOnWatch = false

    /// A workout in progress stays one tap away. The Workouts tab has its own card for a strength workout.
    private var showsResumeBar: Bool { isRecording || (model.activeWorkout != nil && selection != 1) }

    private let items = [
        PGTabItem(title: "Feed", systemImage: "bubble.left.and.bubble.right"),
        PGTabItem(title: "Workouts", systemImage: "dumbbell"),
        PGTabItem(title: "Stats", systemImage: "chart.bar"),
        PGTabItem(title: "Measure", systemImage: "ruler"),
        PGTabItem(title: "Me", systemImage: "person"),
    ]

    var body: some View {
        TabView(selection: $selection) {
            NavigationStack { ProgressaFeedView() }.toolbar(.hidden, for: .tabBar).tag(0)
            NavigationStack { ProgressaWorkoutsView() }.toolbar(.hidden, for: .tabBar).tag(1)
            NavigationStack { ProgressaStatsView() }.toolbar(.hidden, for: .tabBar).tag(2)
            NavigationStack { ProgressaMeasurementsView() }.toolbar(.hidden, for: .tabBar).tag(3)
            NavigationStack { ProgressaMoreView() }.toolbar(.hidden, for: .tabBar).tag(4)
        }
        // The pill floats over the tabs; screens reserve its height through `pgTabBarInset`
        // so list ends and bottom bars (such as Finish workout) stay above it.
        .environment(\.pgTabBarInset, keyboardVisible ? 0 : PGMetrics.tabBarInset + (showsResumeBar || isOnWatch ? LiveResumeBar.height : 0))
        .overlay(alignment: .bottom) {
            if !keyboardVisible {
                VStack(spacing: 8) {
                    if !showsResumeBar, let watch = model.live.watch { WatchLiveBar(watch: watch) }
                    if showsResumeBar {
                        LiveResumeBar(outdoor: model.live.outdoor, rest: model.live.rest, workout: model.activeWorkout) { model.workoutRoute = model.activeWorkout?.id }
                    }
                    PGTabBar(items: items, selection: $selection)
                }.padding(.bottom, 4)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .onChange(of: model.workoutRoute) { route in if route != nil { selection = 1 } }
        .onAppear { if model.workoutRoute != nil { selection = 1 } }
        .sheet(item: $model.linkedPlan) { PlanLinkSheet(planId: $0.id) }
        .onReceive(model.live.outdoor.$phase) { isRecording = $0 != .idle }
        .onReceive(model.live.watch?.objectWillChange.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) {
            DispatchQueue.main.async { isOnWatch = model.live.watch?.outdoorOnWatch != nil }
        }
        .onReceive(model.live.outdoor.$isPresented) { showingRecorder = $0 }
        .fullScreenCover(isPresented: $showingRecorder, onDismiss: { model.live.outdoor.isPresented = false }) {
            OutdoorRecordingView(outdoor: model.live.outdoor, heartRate: model.live.heartRate)
        }
    }
}

struct ProgressaWorkoutsView: View {
    @EnvironmentObject private var model: ProgressaModel
    @State private var showingCreate = false
    @State private var createdWorkoutID: String?
    @State private var showingHealthImport = false
    @State private var importAround: Date = .now
    @State private var finishing: FinishTarget?
    @State private var confirmingDiscard = false
    @State private var isStartingWorkout = false
    @Environment(\.pgAccent) private var accent

    /// Finished workouts grouped by calendar month, newest first, as in the design.
    private var monthGroups: [(month: Date, workouts: [ProgressaWorkout])] {
        let calendar = Calendar.current
        var groups: [(month: Date, workouts: [ProgressaWorkout])] = []
        for workout in model.workouts where !workout.isInProgress {
            let month = calendar.date(from: calendar.dateComponents([.year, .month], from: workout.createdAt)) ?? workout.createdAt
            if let index = groups.firstIndex(where: { $0.month == month }) { groups[index].workouts.append(workout) }
            else { groups.append((month, [workout])) }
        }
        return groups
    }

    var body: some View {
        PGList {
            if let active = model.activeWorkout {
                Section {
                    NavigationLink(value: active.id) {
                        HStack(spacing: PGSpacing.md) {
                            Image(systemName: "dumbbell.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(PGColor.onAccent)
                                .frame(width: 44, height: 44)
                                .background(accent.color, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Continue workout").font(PGFont.micro()).tracking(0.96).textCase(.uppercase).foregroundStyle(accent.text)
                                Text(active.title).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                            }
                            Spacer()
                            if let start = active.startedAt {
                                Text(start, style: .timer).font(PGFont.display(20)).monospacedDigit().foregroundStyle(PGColor.ink)
                            }
                        }
                        .padding(.vertical, PGSpacing.sm)
                    }
                    HStack(spacing: PGSpacing.sm) {
                        Button("Finish now") { finishing = FinishTarget(workoutId: active.id) }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                        Button("Discard") { confirmingDiscard = true }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
                    }
                    .disabled(model.isChangingWorkout)
                }
                .listRowBackground(accent.tint)
            } else {
                Section {
                    Button { Task { await startWorkout() } } label: {
                        Label("New workout", systemImage: "plus")
                    }
                    .buttonStyle(.pgPrimary).disabled(isStartingWorkout || model.isChangingWorkout)
                }
                .pgPlainRow()
            }
            PlansEntrySection()
            WeeklyGoalsEntrySection()
            if case let .cached(savedAt) = model.workoutSyncState {
                Label(
                    savedAt.map { "Offline copy from \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "Offline copy",
                    systemImage: "icloud.slash"
                )
                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                .pgPlainRow()
            }
            ForEach(monthGroups, id: \.month) { group in
                Section {
                    ForEach(group.workouts) { workout in
                        NavigationLink(value: workout.id) { WorkoutListRow(workout: workout) }
                    }
                } header: {
                    HStack {
                        Text(group.month.formatted(.dateTime.month(.wide).year())).pgHeader()
                        Spacer()
                        Text("\(group.workouts.count) workout\(group.workouts.count == 1 ? "" : "s")")
                            .font(PGFont.caption()).foregroundStyle(PGColor.muted).textCase(nil)
                    }
                }
            }
        }
        .navigationTitle("Workouts")
        .navigationDestination(for: String.self) { ProgressaWorkoutDetail(workoutId: $0) }
        .planDestinations()
        .analysisDestinations()
        .navigationDestination(isPresented: Binding(
            get: { createdWorkoutID != nil }, set: { if !$0 { createdWorkoutID = nil } }
        )) {
            if let id = createdWorkoutID { ProgressaWorkoutDetail(workoutId: id) }
        }
        .onChange(of: model.workoutRoute) { id in
            if let id { createdWorkoutID = id; model.workoutRoute = nil }
        }
        .onAppear { if let id = model.workoutRoute { createdWorkoutID = id; model.workoutRoute = nil } }
        .refreshable { await model.refreshWorkouts() }
        .toolbar {
            if isStartingWorkout {
                ProgressView()
            } else {
                Menu {
                    // Primary path: the workout exists immediately, no creation form to fill in first.
                    Button { Task { await startWorkout() } } label: { Label(model.activeWorkout == nil ? "Start Workout" : "Continue Workout", systemImage: "play.fill") }
                    Button { showingCreate = true } label: { Label("New workout from routine…", systemImage: "list.bullet.rectangle") }.disabled(model.activeWorkout != nil)
                    Button { Task { await repeatLast() } } label: { Label("Repeat last workout", systemImage: "arrow.counterclockwise") }
                        .disabled(model.activeWorkout != nil || model.lastStrengthWorkout == nil)
                    Button { model.live.outdoor.open() } label: { Label("Record outdoor workout", systemImage: "location.fill") }
                    Button { importAround = .now; showingHealthImport = true } label: { Label("Import from Apple Health", systemImage: "heart") }
                } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showingCreate) {
            ProgressaWorkoutEditor { id in
                showingCreate = false
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(300))
                    createdWorkoutID = id
                }
            }
        }
        .sheet(item: $finishing) { WorkoutFinishSheet(target: $0, sets: model.live.sets, health: model.live.health) }
        .confirmationDialog("Discard this workout?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
            Button("Discard workout", role: .destructive) {
                Task { if let id = model.activeWorkout?.id { await model.deleteWorkout(id: id) } }
            }
        } message: { Text("The workout and its sets are deleted.") }
        .sheet(isPresented: $showingHealthImport) {
            ProgressaHealthSessionPicker(around: importAround, title: "Import from Health") { session in
                if let id = await model.importHealthSession(session) { createdWorkoutID = id; return true }
                return false
            }
        }
    }

    /// Creates a blank workout immediately and opens it — no separate "save workout" step
    /// before the user can start adding exercises.
    private func repeatLast() async {
        isStartingWorkout = true
        defer { isStartingWorkout = false }
        if let id = await model.repeatLastWorkout() { createdWorkoutID = id }
    }

    private func startWorkout() async {
        isStartingWorkout = true
        defer { isStartingWorkout = false }
        if let id = await model.createWorkout(title: "Workout", createdAt: .now, exercises: []) {
            createdWorkoutID = id
        }
    }
}

private struct WorkoutListRow: View {
    @EnvironmentObject private var model: ProgressaModel
    let workout: ProgressaWorkout

    var body: some View {
        HStack(spacing: PGSpacing.md) {
            Image(systemName: isCardio ? "figure.run" : "dumbbell")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(PGColor.ink)
                .frame(width: 44, height: 44)
                .background(PGColor.surfaceRaised, in: RoundedRectangle(cornerRadius: PGRadius.control, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.title).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                Text(workout.createdAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                if !workout.exercises.isEmpty {
                    Text("\(workout.exercises.count) exercise\(workout.exercises.count == 1 ? "" : "s"), \(workout.totalSets) set\(workout.totalSets == 1 ? "" : "s")")
                        .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var isCardio: Bool { workout.exercises.isEmpty && model.healthMetadata[workout.id] != nil }
}

struct ProgressaWorkoutDetail: View {
    @Environment(\.pgTabBarInset) private var tabBarInset
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let workoutId: String
    @State private var showingEdit = false
    @State private var confirmingDelete = false
    @State private var showingAddExercise = false
    @State private var setTarget: SetEditTarget?
    @State private var showingHealthPicker = false
    @State private var editingBase: ProgressaExercise?
    @State private var showingSequence = false
    @State private var showingTimes = false
    @State private var editMode: EditMode = .inactive
    @State private var finishing: FinishTarget?
    @State private var showingSettings = false
    @StateObject private var editor = SetFieldEditor()
    @FocusState private var focus: SetFieldEditor.Field?

    private var workout: ProgressaWorkout? { model.workouts.first { $0.id == workoutId } }

    var body: some View {
        PGList {
            if let workout {
                Section {
                    if let start = workout.startedAt {
                        LabeledContent("Started", value: start.formatted(date: .abbreviated, time: .shortened))
                        if let end = workout.endedAt {
                            LabeledContent("Finished", value: end.formatted(date: .abbreviated, time: .shortened))
                            LabeledContent("Duration", value: Duration.seconds(end.timeIntervalSince(start)).formatted(.time(pattern: .hourMinute)))
                        } else {
                            HStack {
                                Label("In progress", systemImage: "timer").foregroundStyle(PGColor.muted)
                                Spacer()
                                Text(start, style: .timer).font(PGFont.display(24)).monospacedDigit().foregroundStyle(PGColor.ink)
                            }
                        }
                    } else {
                        LabeledContent("Date", value: workout.createdAt.formatted(date: .long, time: .shortened))
                    }
                    Button("Edit workout times") { showingTimes = true }.font(PGFont.captionBold())
                    if let location = workout.location { LabeledContent("Location", value: location) }
                }
                if workout.exercises.isEmpty {
                    Section {
                        VStack(spacing: PGSpacing.md) {
                            Image(systemName: "dumbbell").font(.system(size: 32)).foregroundStyle(PGColor.muted)
                            Text("No exercises added yet").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                            Text("Add exercises to start tracking sets.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                            Button { showingAddExercise = true } label: { Label("Add exercise", systemImage: "plus") }
                                .buttonStyle(.pgPrimary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .listRowBackground(Color.clear)
                    }
                }
                ForEach(workout.exercises) { exercise in
                    Section {
                        WorkoutSetTable(sets: model.live.sets, editor: editor, exercise: exercise, workoutId: workoutId, focus: $focus) {
                            setTarget = SetEditTarget(workoutId: workoutId, block: exercise, workoutSet: $0)
                        }
                        HStack(spacing: PGSpacing.sm) {
                            Button { model.live.sets.addSet(to: exercise, in: workoutId) } label: {
                                Label("Add set", systemImage: "plus")
                            }
                            .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                            Menu {
                                Button("For New Sets", systemImage: "plus") { setTarget = SetEditTarget(workoutId: workoutId, block: exercise, workoutSet: nil) }
                                if !exercise.sets.isEmpty { Button("For Logged Sets", systemImage: "pencil") { editingBase = exercise } }
                            } label: { Label("Base weight", systemImage: "scalemass") }
                                .buttonStyle(PGSecondaryButtonStyle())
                        }
                        .buttonStyle(.borderless)
                        .padding(.vertical, 4)
                    } header: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(exercise.name).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink).textCase(nil)
                                if let sequence = exercise.sequenceID, let round = exercise.sequenceRound {
                                    let ids = workout.exercises.compactMap(\.sequenceID).reduce(into: [String]()) { ids, id in
                                        if !ids.contains(id) { ids.append(id) }
                                    }
                                    Text("Sequence \((ids.firstIndex(of: sequence) ?? 0) + 1) · Round \(round)")
                                        .font(PGFont.caption()).foregroundStyle(PGColor.muted).textCase(nil)
                                }
                            }
                            Text("\(exercise.sets.count) set\(exercise.sets.count == 1 ? "" : "s")").font(PGFont.caption()).foregroundStyle(PGColor.muted).textCase(nil)
                            Spacer()
                            Button(role: .destructive) { Task { await model.deleteExercise(workoutId: workoutId, blockId: exercise.id) } } label: {
                                Image(systemName: "trash")
                            }.buttonStyle(PGRoundButtonStyle(tint: PGColor.danger)).accessibilityLabel("Delete \(exercise.name)").frame(minWidth: 44, minHeight: 44)
                        }
                    }
                }
                .onMove { source, destination in Task { await model.moveExercises(workoutId: workoutId, from: source, to: destination) } }
                if let metadata = model.healthMetadata[workoutId] {
                    ProgressaHealthMetadataSection(value: metadata)
                    Section {
                        Button("Unlink Apple Health", role: .destructive) { Task { await model.unlinkHealthSession(workoutId: workoutId) } }
                    }
                } else {
                    Section {
                        Button { showingHealthPicker = true } label: { Label("Link Apple Health workout", systemImage: "heart") }
                            .foregroundStyle(PGColor.heart)
                    } header: { Text("Apple Health").pgHeader() }
                }
            }
        }
        // The Finish bar carries the tab-bar room itself, so the list does not add it twice.
        .environment(\.pgTabBarInset, workout?.isInProgress == true && workout?.startedAt != nil ? 0 : tabBarInset)
        .safeAreaInset(edge: .bottom) {
            if focus != nil, let workout {
                SetKeyboardBar(workout: workout, sets: model.live.sets, editor: editor, focus: $focus)
                    .padding(.bottom, tabBarInset) // zero while the keyboard is up; a hardware keyboard shows none
            } else if let workout, workout.isInProgress {
                WorkoutBottomBar(rest: model.live.rest) { finishing = FinishTarget(workoutId: workoutId) }
                .padding(.horizontal, PGSpacing.lg).padding(.top, PGSpacing.sm)
                .padding(.bottom, PGSpacing.sm + tabBarInset)
                .background(PGColor.background)
            }
        }
        .navigationTitle(workout?.title ?? "Workout")
        .task {
            editor.rules.usesPounds = model.measurementUnitSystem == .imperial
            guard !ProgressaRootView.isWorkoutPreview else { return }
            await model.refreshWorkout(id: workoutId); await model.loadHealthMetadata(workoutId: workoutId)
            guard let workout else { return }
            await model.live.sets.resumeAfterLaunch(in: workout)
            if workout.isInProgress { await model.live.health.requestAccess(); model.live.restartHeartRate() }
        }
        .task(id: workout?.exercises.map(\.exerciseId)) { if let workout { await model.live.sets.loadPrevious(for: workout) } }
        .modifier(SetEntrySaving(workoutId: workoutId, sets: model.live.sets, editor: editor, focus: $focus))
        .sheet(item: $finishing) { WorkoutFinishSheet(target: $0, sets: model.live.sets, health: model.live.health) }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                WorkoutSettingsView(rest: model.live.rest, health: model.live.health)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } } }
            }
            .environment(\.pgTabBarInset, 0)
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Add Exercise", systemImage: "plus") { showingAddExercise = true }
                    Button("Add Sequence", systemImage: "repeat") { showingSequence = true }
                } label: { Image(systemName: "plus").accessibilityLabel("Add exercises") }.disabled(workout == nil)
                Menu {
                    Button("Edit Workout", systemImage: "pencil") { showingEdit = true }
                    Button("Edit Times", systemImage: "clock") { showingTimes = true }
                    Button(editMode.isEditing ? "Done Reordering" : "Reorder Exercises", systemImage: "arrow.up.arrow.down") {
                        editMode = editMode.isEditing ? .inactive : .active
                    }
                    Button("Workout Settings", systemImage: "gearshape") { showingSettings = true }
                    Button("Delete Workout", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                } label: { Image(systemName: "ellipsis").accessibilityLabel("Workout options") }.disabled(workout == nil)
            }
        }
        .environment(\.editMode, $editMode)
        .sheet(isPresented: $showingTimes) { if let workout { WorkoutTimesEditor(workout: workout) } }
        .sheet(item: $editingBase) { LoggedBaseEditor(workout: workoutId, exercise: $0) }
        .sheet(isPresented: $showingSequence) { WorkoutSequenceEditor(workoutID: workoutId) }
        .sheet(isPresented: $showingEdit) { if let workout { ProgressaWorkoutEditor(workout: workout) } }
        .sheet(isPresented: $showingAddExercise) {
            ProgressaExercisePicker { input in
                Task { if await model.addExercise(input, workoutId: workoutId) { showingAddExercise = false } }
            }
        }
        .sheet(item: $setTarget) { target in ProgressaSetEditor(target: target) }
        .sheet(isPresented: $showingHealthPicker) {
            ProgressaHealthSessionPicker(around: workout?.createdAt ?? .now, title: "Link Apple Health") { session in
                await model.linkHealthSession(session, workoutId: workoutId)
            }
        }
        .confirmationDialog("Delete this workout?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete workout", role: .destructive) {
                Task { if await model.deleteWorkout(id: workoutId) { dismiss() } }
            }
        }
    }
}

private struct WorkoutTimesEditor: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let workout: ProgressaWorkout
    @State private var start: Date
    @State private var end: Date
    @State private var finished: Bool

    init(workout: ProgressaWorkout) {
        self.workout = workout
        _start = State(initialValue: workout.startedAt ?? workout.createdAt)
        _end = State(initialValue: workout.endedAt ?? max(workout.createdAt, .now))
        _finished = State(initialValue: !workout.isInProgress)
    }

    var body: some View {
        NavigationStack {
            PGForm {
                DatePicker("Started", selection: $start, in: ...Date.now)
                Toggle("Finished", isOn: $finished)
                if finished { DatePicker("Finished", selection: $end, in: start...max(start, .now)) }
                if !finished { Text("Without an end time, this workout stays in progress.").foregroundStyle(PGColor.muted) }
            }
            .navigationTitle("Workout Times")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { if await model.saveWorkoutTiming(id: workout.id, startedAt: start, endedAt: finished ? end : nil) { dismiss() } }
                    }.disabled(model.isChangingWorkout || (finished && end < start))
                }
            }
        }
    }
}

private struct WorkoutSequenceEditor: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let workoutID: String
    @State private var exercises: [ProgressaExerciseInput] = []
    @State private var rounds = 3
    @State private var picking = false

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    Stepper("\(rounds) rounds", value: $rounds, in: 1...20)
                } footer: { Text("Complete these exercises in order, then repeat. Log your sets as you go.") }
                Section("Exercises in Each Round") {
                    ForEach(Array(exercises.enumerated()), id: \.element.id) { index, input in
                        HStack { Text("\(index + 1)").foregroundStyle(PGColor.muted); Text(input.exercise.name) }
                    }
                    .onDelete { exercises.remove(atOffsets: $0) }
                    .onMove { exercises.move(fromOffsets: $0, toOffset: $1) }
                    Button("Choose Exercise", systemImage: "plus") { picking = true }.disabled(exercises.count >= 12)
                }
                if exercises.count >= 2 {
                    Section("Preview") {
                        Text("\(exercises.map { $0.exercise.name }.joined(separator: " → "))")
                        Text("Repeat \(rounds) times · \(rounds * exercises.count) exercise blocks").foregroundStyle(PGColor.muted)
                    }
                }
            }
            .navigationTitle("Add Sequence")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(model.isChangingWorkout) }
                ToolbarItem(placement: .primaryAction) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            if await model.addSequence(workoutId: workoutID, exercises: exercises.map(\.exercise), rounds: rounds) { dismiss() }
                        }
                    }.disabled(exercises.count < 2 || model.isChangingWorkout)
                }
            }
            .sheet(isPresented: $picking) {
                ProgressaExercisePicker(configureSets: false) { input in exercises.append(input); picking = false }
            }
            .interactiveDismissDisabled(model.isChangingWorkout)
        }
    }
}

private struct ProgressaWorkoutEditor: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let workout: ProgressaWorkout?
    @State private var title: String
    @State private var createdAt: Date
    @State private var isSaving = false
    @State private var exercises: [ProgressaExerciseInput] = []
    @State private var showingExercisePicker = false
    @State private var selectedRoutineID: String?
    @State private var copyRoutineWeights = true
    let onCreated: ((String) -> Void)?

    init(workout: ProgressaWorkout? = nil, onCreated: ((String) -> Void)? = nil) {
        self.workout = workout
        self.onCreated = onCreated
        _title = State(initialValue: workout?.title ?? "Workout")
        _createdAt = State(initialValue: workout?.createdAt ?? .now)
    }

    var body: some View {
        NavigationStack {
            PGForm {
                TextField("Workout title", text: $title)
                DatePicker("Date", selection: $createdAt)
                if workout == nil {
                    Section("Template") {
                        Picker("From routine", selection: $selectedRoutineID) {
                            Text("No routine").tag(nil as String?)
                            ForEach(model.routines) { routine in Text(routine.name).tag(Optional(routine.id)) }
                        }
                        if selectedRoutineID != nil {
                            Toggle("Copy weights", isOn: $copyRoutineWeights)
                            Text(copyRoutineWeights ? "Copies reps and weights" : "Copies reps only")
                                .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                    }
                    Section("Exercises") {
                        ForEach(exercises) { item in
                            VStack(alignment: .leading) {
                                Text(item.exercise.name).font(PGFont.headline())
                                Text("\(item.sets.count) set\(item.sets.count == 1 ? "" : "s")").foregroundStyle(PGColor.muted)
                            }
                        }.onDelete { exercises.remove(atOffsets: $0) }.onMove { exercises.move(fromOffsets: $0, toOffset: $1) }
                        Button { showingExercisePicker = true } label: { Label("Add exercise", systemImage: "plus.circle") }
                    }
                }
            }
            .navigationTitle(workout == nil ? "New workout" : "Edit workout")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            isSaving = true
                            let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                            if let workout {
                                let success = await model.updateWorkout(id: workout.id, title: cleanTitle, createdAt: createdAt)
                                isSaving = false
                                if success { dismiss() }
                            } else {
                                let id = await model.createWorkout(title: cleanTitle, createdAt: createdAt, exercises: exercises)
                                isSaving = false
                                if let id { onCreated?(id); dismiss() }
                            }
                        }
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSaving)
                }
            }
            .sheet(isPresented: $showingExercisePicker) {
                ProgressaExercisePicker { input in exercises.append(input); showingExercisePicker = false }
            }
            .task { if workout == nil && model.routines.isEmpty { await model.loadRoutines() } }
            .onChange(of: selectedRoutineID) { id in Task { await applyRoutine(id) } }
            .onChange(of: copyRoutineWeights) { _ in Task { await applyRoutine(selectedRoutineID) } }
        }
    }

    @MainActor
    private func applyRoutine(_ id: String?) async {
        guard let id else { return }
        let detail: ProgressaRoutineDetail?
        if let cached = model.routineDetails[id] { detail = cached }
        else { detail = await model.loadRoutine(id: id) }
        guard let detail else { return }
        exercises = detail.workoutExercises(copyWeights: copyRoutineWeights)
        title = detail.routine.name
    }
}

private struct SetEditTarget: Identifiable {
    let workoutId: String
    let block: ProgressaExercise
    let workoutSet: ProgressaWorkoutSet?
    var id: String { workoutSet?.id ?? "new-\(block.id)" }
}

private func formattedNumber(_ value: Double) -> String {
    value.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", value) : String(format: "%.1f", value)
}

/// Step 1 of the add-exercise wizard: search-first selection. Per design, the user is never
/// shown the full unfiltered catalogue — results only appear once they type a query.
struct ProgressaExercisePicker: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [ProgressaExerciseLibraryItem] = []
    @State private var isSearching = false
    @State private var path: [ProgressaExerciseLibraryItem] = []
    @State private var customName = ""
    @State private var customWeightType: ProgressaWeightType = .standard
    @State private var isCreatingCustom = false
    var configureSets = true
    let onSave: (ProgressaExerciseInput) -> Void

    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack(path: $path) {
            PGForm {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(PGColor.muted)
                        TextField("Search exercises", text: $query)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .accessibilityIdentifier("exerciseSearch")
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .accessibilityLabel("Clear search").buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
                        }
                    }
                }
                Section("Exercise") {
                    if trimmedQuery.isEmpty {
                        Label("Search for an exercise by name.", systemImage: "magnifyingglass")
                            .foregroundStyle(PGColor.muted)
                    } else if isSearching {
                        ProgressView()
                    } else if results.isEmpty {
                        Text("No exercises match “\(trimmedQuery)”.").foregroundStyle(PGColor.muted)
                    } else {
                        ForEach(results) { exercise in
                            Button {
                                if configureSets { path.append(exercise) }
                                else { onSave(ProgressaExerciseInput(exercise: exercise, sets: [])) }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(exercise.name).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                                        if let group = exercise.muscleGroup { Text(group).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                                    }
                                    Spacer()
                                    Image(systemName: configureSets ? "chevron.right" : "plus").foregroundStyle(PGColor.muted)
                                }
                            }
                        }
                    }
                }
                DisclosureGroup("Create Custom Exercise") {
                    TextField("Exercise name", text: $customName)
                    Picker("Weight type", selection: $customWeightType) {
                        Text("Standard").tag(ProgressaWeightType.standard)
                        Text("Bodyweight").tag(ProgressaWeightType.bodyweight)
                        Text("Assisted").tag(ProgressaWeightType.assisted)
                    }
                    Button("Create and continue") {
                        Task {
                            isCreatingCustom = true
                            if let created = await model.createCustomExercise(name: customName, weightType: customWeightType) {
                                customName = ""
                                if configureSets { path.append(created) }
                                else { onSave(ProgressaExerciseInput(exercise: created, sets: [])) }
                            }
                            isCreatingCustom = false
                        }
                    }.disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isCreatingCustom)
                }
            }
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: query) {
                guard !trimmedQuery.isEmpty else { results = []; isSearching = false; return }
                isSearching = true
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                let found = await model.searchExercises(trimmedQuery)
                guard !Task.isCancelled else { return }
                results = found
                isSearching = false
            }
            .navigationDestination(for: ProgressaExerciseLibraryItem.self) { exercise in
                ExerciseSetupStep(exercise: exercise) { input in onSave(input) }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// Step 2 of the add-exercise wizard: configure the initial weight/reps and how many sets to
/// create, with the most recently logged weight shown as reference and default.
private struct DraftSetRow: Identifiable {
    let id = UUID()
    var weightText: String
    var repsText: String
    var suggestedWeightText: String = ""
    var suggestedRepsText: String = ""
}

/// Step 2 of the add-exercise wizard: an editable per-set table (weight + reps), with previous
/// workout values shown as suggestions so new entries are still deliberate user input.
private struct LoggedBaseEditor: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let workout: String
    let exercise: ProgressaExercise
    @State private var value = ""
    @State private var keepTotal = false
    @State private var busy = false
    @State private var error: String?

    private var kilograms: Double? {
        guard let n = parsedDouble(value), n.isFinite, n >= 0 else { return nil }
        return model.workoutWeightForStorage(n)
    }

    var body: some View {
        NavigationStack {
            PGForm {
                Section {
                    LabeledContent("Base (\(model.workoutWeightUnit))") {
                        TextField("0", text: $value).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    Picker("Keep", selection: $keepTotal) {
                        Text("Added weight").tag(false)
                        Text("Total weight").tag(true)
                    }.pickerStyle(.segmented)
                } header: { Text(exercise.name) } footer: {
                    Text(keepTotal ? "The logged totals stay the same. The base is included in each total." : "The base replaces the old base. Each set keeps its added weight.")
                }
                if let kg = kilograms {
                    Section("Updated totals") {
                        ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { i, item in
                            LabeledContent("Set \(i + 1)", value: model.workoutWeightText(keepTotal ? item.weightKg ?? 0 : (item.addedWeightKg ?? 0) + kg))
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(PGColor.danger) }
            }
            .navigationTitle("Logged base weight")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let kg = kilograms else { return }
                        busy = true
                        Task {
                            defer { busy = false }
                            do {
                                try await model.correctLoggedBase(kg, workout: workout, exercise: exercise, keepTotal: keepTotal)
                                dismiss()
                            } catch { self.error = error.localizedDescription }
                        }
                    }.disabled(busy || kilograms == nil || (keepTotal && exercise.sets.contains { ($0.weightKg ?? 0) < (kilograms ?? 0) }))
                }
            }
            .onAppear {
                let bases = Set(exercise.sets.map { $0.baseWeightKg ?? 0 })
                if bases.count == 1, let kg = bases.first { value = String(model.workoutWeightForDisplay(kg)) }
            }
            .interactiveDismissDisabled(busy)
        }
    }
}

private struct ExerciseBaseSection: View {
    @EnvironmentObject private var model: ProgressaModel
    let exerciseID: String
    @State private var value = ""
    @State private var saved: Double?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        Section {
            HStack {
                Text("Equipment base")
                Spacer()
                TextField("0", text: $value).keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing).accessibilityLabel("Equipment base weight")
                Text(model.workoutWeightUnit)
            }
            Button("Save base for new sets") {
                guard let number = parsedDouble(value), number.isFinite, number >= 0 else { return }
                Task {
                    busy = true
                    defer { busy = false }
                    do {
                        try await model.setExerciseBase(model.workoutWeightForStorage(number), id: exerciseID)
                        saved = number
                        error = nil
                    } catch { self.error = error.localizedDescription }
                }
            }.disabled(busy || parsedDouble(value) == nil || (parsedDouble(value) ?? -1) < 0 || parsedDouble(value) == saved)
            if let error { Text(error).foregroundStyle(PGColor.danger) }
        } footer: { Text("Enter the added weight for each set. The total includes this base.") }
        .task(id: exerciseID) {
            do {
                let kg = try await model.exerciseBase(exerciseID)
                value = String(model.workoutWeightForDisplay(kg))
                saved = parsedDouble(value)
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct ExerciseSetupStep: View {
    @Environment(\.pgAccent) private var accent
    @EnvironmentObject private var model: ProgressaModel
    let exercise: ProgressaExerciseLibraryItem
    let onSave: (ProgressaExerciseInput) -> Void

    @State private var rows: [DraftSetRow] = []
    @State private var rir = ""
    @State private var side = ""
    @State private var isWarmup = false
    @State private var lastUsedWeightKg: Double?
    @State private var loadedPreviousStructure = false
    @State private var isLoadingHistory = true

    var body: some View {
        PGForm {
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Step 2 of 2").font(PGFont.micro()).tracking(0.96).textCase(.uppercase).foregroundStyle(PGColor.muted)
                    Text(exercise.name).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                    if let group = exercise.muscleGroup { Text(group).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                }
            }
            ExerciseBaseSection(exerciseID: exercise.id)
            Section("Previous data") {
                if isLoadingHistory {
                    ProgressView()
                } else if let lastUsedWeightKg {
                    Label(
                        loadedPreviousStructure
                            ? "Previous set values are suggested below. Last used: \(model.workoutWeightText(lastUsedWeightKg))"
                            : "Last used: \(model.workoutWeightText(lastUsedWeightKg))",
                        systemImage: "clock.arrow.circlepath"
                    ).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    if loadedPreviousStructure {
                        HStack(spacing: PGSpacing.sm) {
                            Button("Same as last time") { fillFromLastTime(extraReps: 0) }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                            Button("+1 rep") { fillFromLastTime(extraReps: 1) }.buttonStyle(PGSecondaryButtonStyle())
                        }
                    }
                } else {
                    Text("No previous data available yet.").foregroundStyle(PGColor.muted)
                }
            }
            Section("Sets · added weight") {
                ForEach($rows) { $row in
                    HStack {
                        Text("\(rowNumber(row))").font(PGFont.display(16)).frame(width: 32, height: 32)
                            .background(PGColor.surfaceRaised, in: Circle()).accessibilityLabel("Set \(rowNumber(row))")
                        TextField(row.suggestedWeightText.isEmpty ? "Weight" : row.suggestedWeightText, text: $row.weightText)
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                        Text(model.workoutWeightUnit).font(PGFont.micro()).foregroundStyle(PGColor.muted)
                        TextField(row.suggestedRepsText.isEmpty ? "Reps" : row.suggestedRepsText, text: $row.repsText)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 44)
                        Text("reps").font(PGFont.micro()).foregroundStyle(PGColor.muted)
                    }
                }.onDelete { rows.remove(atOffsets: $0) }
                Button {
                    rows.append(DraftSetRow(
                        weightText: "",
                        repsText: "",
                        suggestedWeightText: rows.last?.suggestedWeightText ?? "",
                        suggestedRepsText: rows.last?.suggestedRepsText ?? ""
                    ))
                } label: { Label("Add set", systemImage: "plus") }
                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).buttonStyle(.borderless)
            }
            Section("Advanced (applies to all sets above)") {
                TextField("RIR (optional)", text: $rir).keyboardType(.decimalPad)
                HStack(spacing: PGSpacing.sm) {
                    ForEach(0..<5) { value in
                        Button(value == 4 ? "4+" : "\(value)") { rir = rir == "\(value)" ? "" : "\(value)" }
                            .buttonStyle(PGSecondaryButtonStyle(tint: rir == "\(value)" ? accent.text : nil, fullWidth: true))
                            .accessibilityLabel("\(value) reps in reserve")
                    }
                }
                Picker("Side", selection: $side) {
                    Text("Both").tag(""); Text("Left").tag("L"); Text("Right").tag("R")
                }
                .pickerStyle(.segmented)
                Toggle("Warm-up sets", isOn: $isWarmup)
            }
        }
        .navigationTitle("Set details")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            async let previous = model.previousSetStructure(exerciseId: exercise.id)
            async let lastWeight = model.lastUsedWeight(exerciseId: exercise.id)
            let (previousSets, weight) = await (previous, lastWeight)
            lastUsedWeightKg = weight
            if !previousSets.isEmpty {
                loadedPreviousStructure = true
                rows = previousSets.map {
                    DraftSetRow(
                        weightText: "",
                        repsText: "",
                        suggestedWeightText: $0.weightKg.map { formattedNumber(model.workoutWeightForDisplay($0)) } ?? "",
                        suggestedRepsText: $0.reps.map(String.init) ?? ""
                    )
                }
            } else {
                let defaultWeightText = weight.map { formattedNumber(model.workoutWeightForDisplay($0)) } ?? ""
                rows = (0..<3).map { _ in DraftSetRow(weightText: "", repsText: "", suggestedWeightText: defaultWeightText) }
            }
            isLoadingHistory = false
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Add to workout") {
                    onSave(ProgressaExerciseInput(exercise: exercise, sets: setInputs))
                }.disabled(!isValid)
            }
        }
    }

    private func fillFromLastTime(extraReps: Int) {
        for index in rows.indices {
            rows[index].weightText = rows[index].suggestedWeightText
            rows[index].repsText = parsedInt(rows[index].suggestedRepsText).map { String($0 + extraReps) } ?? ""
        }
    }

    private func rowNumber(_ row: DraftSetRow) -> Int { (rows.firstIndex { $0.id == row.id } ?? 0) + 1 }

    private var setInputs: [ProgressaSetInput] {
        rows.map { row in
            ProgressaSetInput(
                weightKg: parsedDouble(row.weightText).map(model.workoutWeightForStorage), reps: parsedInt(row.repsText),
                rir: parsedDouble(rir), side: side.isEmpty ? nil : side, isWarmup: isWarmup
            )
        }
    }

    private var isValid: Bool { !rows.isEmpty && setInputs.allSatisfy(\.isValidForEntry) }
}

private struct ProgressaSetEditor: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let target: SetEditTarget
    @State private var weight: String
    @State private var reps: String
    @State private var rir: String
    @State private var side: String
    @State private var isWarmup: Bool
    @State private var isSaving = false
    @State private var didPrepareWeight = false

    init(target: SetEditTarget) {
        self.target = target
        _weight = State(initialValue: target.workoutSet?.addedWeightKg.map { String($0) } ?? "")
        _reps = State(initialValue: target.workoutSet?.reps.map(String.init) ?? "")
        _rir = State(initialValue: target.workoutSet?.rir.map { String($0) } ?? "")
        _side = State(initialValue: target.workoutSet?.side ?? "")
        _isWarmup = State(initialValue: target.workoutSet?.isWarmup ?? false)
    }

    var body: some View {
        NavigationStack {
            PGForm {
                if target.workoutSet == nil { ExerciseBaseSection(exerciseID: target.block.exerciseId) }
                Section {
                    PGStepperField(label: "Added weight", text: $weight, unit: model.workoutWeightUnit, step: model.workoutWeightUnit == "lb" ? 5 : 2.5)
                        .padding(.vertical, 4)
                    PGStepperField(label: "Reps", text: $reps, unit: "reps", step: 1, keyboard: .numberPad)
                        .padding(.vertical, 4)
                } header: {
                    Text(target.block.name).font(PGFont.cardTitle()).foregroundStyle(PGColor.ink).textCase(nil)
                }
                Section {
                    TextField("RIR (optional)", text: $rir).keyboardType(.decimalPad)
                    Picker("Side", selection: $side) {
                        Text("Both").tag(""); Text("Left").tag("L"); Text("Right").tag("R")
                    }
                    .pickerStyle(.segmented)
                    Toggle(isOn: $isWarmup) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Warm-up set")
                            Text("Shown as W").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                    }
                }
            }
            .navigationTitle(target.workoutSet == nil ? "Add set" : "Edit set")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                guard !didPrepareWeight else { return }
                didPrepareWeight = true
                if let kilograms = target.workoutSet?.addedWeightKg {
                    weight = String(model.workoutWeightForDisplay(kilograms))
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            isSaving = true
                            let input = ProgressaSetInput(
                                weightKg: (target.workoutSet?.baseWeightKg ?? 0) > 0 ? model.workoutWeightForStorage(parsedDouble(weight) ?? 0) + (target.workoutSet?.baseWeightKg ?? 0) : parsedDouble(weight).map(model.workoutWeightForStorage), reps: parsedInt(reps), rir: parsedDouble(rir),
                                side: side.isEmpty ? nil : side, isWarmup: isWarmup
                            )
                            let success = if let set = target.workoutSet {
                                await model.updateSet(input, workoutId: target.workoutId, blockId: target.block.id, setId: set.id)
                            } else {
                                await model.addSet(input, workoutId: target.workoutId, blockId: target.block.id)
                            }
                            isSaving = false
                            if success { dismiss() }
                        }
                    }.disabled(isSaving || parsedInt(reps) == nil || (parsedInt(reps) ?? 0) <= 0)
                }
            }
        }
    }
}

private func parsedDouble(_ value: String) -> Double? {
    let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
    return cleaned.isEmpty ? nil : Double(cleaned)
}

private func parsedInt(_ value: String) -> Int? {
    let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines)
    return cleaned.isEmpty ? nil : Int(cleaned)
}

private struct QuantivitaConsentView: View {
    @EnvironmentObject private var model: ProgressaModel
    var body: some View {
        Group {
            if model.session == nil {
                ProgressaLoginView()
                    .safeAreaInset(edge: .bottom) {
                        Button("Cancel connection", role: .cancel) {
                            Task { await model.finishQuantivitaConnect(approved: false) }
                        }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(model.isLoading).padding()
                    }
            } else {
                NavigationStack {
                    VStack(spacing: PGSpacing.xl) {
                        Spacer(minLength: 0)
                        PGLogoMark(size: 72)
                        Text("Connect Quantivita?").font(PGFont.title()).foregroundStyle(PGColor.ink)
                        Text("Quantivita may read your Progressa workouts, exercises, sets, reps, weight and volume.")
                            .font(PGFont.body()).multilineTextAlignment(.center).foregroundStyle(PGColor.muted)
                        if model.isLoading { ProgressView("Connecting…") }
                        Spacer(minLength: 0)
                        Button("Allow") { Task { await model.finishQuantivitaConnect(approved: true) } }
                            .buttonStyle(.pgPrimary).disabled(model.isLoading)
                        Button("Cancel", role: .cancel) { Task { await model.finishQuantivitaConnect(approved: false) } }
                            .buttonStyle(PGSecondaryButtonStyle(fullWidth: true)).disabled(model.isLoading)
                    }
                    .padding(PGSpacing.xl)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(PGColor.background.ignoresSafeArea())
                    .navigationTitle("App connection").navigationBarTitleDisplayMode(.inline)
                }
            }
        }
        .interactiveDismissDisabled()
        .alert("Progressa", isPresented: Binding(
            get: { model.message != nil }, set: { if !$0 { model.message = nil } }
        )) { Button("OK") { model.message = nil } } message: { Text(model.message ?? "") }
    }
}
