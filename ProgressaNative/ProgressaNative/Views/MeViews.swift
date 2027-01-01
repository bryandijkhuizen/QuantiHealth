import PhotosUI
import SwiftUI
import UIKit

struct ProgressaMoreView: View {
    @EnvironmentObject private var app: ProgressaModel
    @EnvironmentObject private var notifications: ProgressaNotificationModel
    @StateObject private var model = NutritionModel()
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var confirmingAvatarRemoval = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: PGSpacing.lg) {
                    HStack(spacing: PGSpacing.lg) {
                        ProgressaAvatarView(
                            path: app.profile?.avatarPath, fallback: app.profile?.fullName ?? "?",
                            session: app.session, size: 72
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.profile?.fullName ?? "Profile").font(PGFont.cardTitle()).foregroundStyle(PGColor.ink)
                            if let handle = app.profile?.handle {
                                Text("@\(handle)").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                            }
                        }
                        Spacer(minLength: 0)
                        if app.isUploadingAvatar { ProgressView() }
                    }
                    HStack(spacing: PGSpacing.sm) {
                        PhotosPicker(selection: $selectedPhoto, matching: .images) {
                            Label("Change photo", systemImage: "photo")
                        }
                        .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                        if app.profile?.avatarPath != nil {
                            Button("Remove", role: .destructive) { confirmingAvatarRemoval = true }
                                .buttonStyle(PGSecondaryButtonStyle(role: .destructive))
                        }
                    }
                }
                .padding(.vertical, PGSpacing.sm)
            }
            .pgRow()
            Section {
                NavigationLink(value: PlanRoute.plans) {
                    PGNavRow(title: "Training plans", subtitle: "Weeks planned ahead, on your calendar", systemImage: "calendar")
                }
                NavigationLink { ProgressaRoutinesView() } label: {
                    PGNavRow(title: "My routines", subtitle: "Templates to start a workout from", systemImage: "list.bullet.rectangle")
                }
                NavigationLink { ProgressaCustomExercisesView() } label: {
                    PGNavRow(title: "My exercises", subtitle: "Exercises you created", systemImage: "figure.strengthtraining.traditional")
                }
                WorkoutSettingsLink(live: app.live)
                StravaSettingsLink(strava: app.strava)
                NavigationLink { SupplementsView(model: model) } label: {
                    PGNavRow(title: "Supplements", subtitle: "Intake, reminders and streaks", systemImage: "pills")
                }
            } header: { Text("Training").pgHeader() }
            .pgRow()
            ProSection()
            Section {
                if let userId = app.session?.userId {
                    NavigationLink(value: SocialRoute.person(userId)) {
                        PGNavRow(title: "My profile", subtitle: "Your posts and followers, as others see them", systemImage: "person.text.rectangle")
                    }
                }
                NavigationLink(value: SocialRoute.friends) {
                    PGNavRow(title: "Friends", subtitle: "Find people, answer requests, invite", systemImage: "person.2")
                }
                NavigationLink(value: SocialRoute.notifications) {
                    PGNavRow(title: "Notifications", subtitle: "Likes, comments and follow requests", systemImage: "bell")
                }
                .badge(notifications.status.unread)
                NavigationLink(value: SocialRoute.notificationSettings) {
                    PGNavRow(title: "Notification settings", subtitle: "What you get a message about", systemImage: "slider.horizontal.3")
                }
                NavigationLink(value: SocialRoute.people(.list(.blocked))) {
                    PGNavRow(title: "Blocked people", systemImage: "hand.raised")
                }
                NavigationLink(value: SocialRoute.people(.list(.muted))) {
                    PGNavRow(title: "Muted people", systemImage: "speaker.slash")
                }
                if notifications.status.isModerator {
                    NavigationLink(value: SocialRoute.reports) {
                        PGNavRow(title: "Reports", subtitle: "Reported posts, comments and people", systemImage: "flag")
                    }
                    .badge(notifications.status.openReports)
                }
            } header: { Text("Friends").pgHeader() }
            .pgRow()
            Section {
                NavigationLink { ProgressaProfileSettingsView() } label: {
                    PGNavRow(title: "Profile & account", subtitle: "Name, units, privacy, delete account", systemImage: "person.crop.circle")
                }
                NavigationLink { ProgressaAppearanceView() } label: {
                    PGNavRow(title: "Appearance", subtitle: "Light, dark and accent colour", systemImage: "paintpalette")
                }
            } header: { Text("Account").pgHeader() }
            .pgRow()
            Section {
                Link(destination: ProgressaLegal.privacy) {
                    PGNavRow(title: "Privacy Policy", subtitle: "What we store and why", systemImage: "hand.raised")
                }
                Link(destination: ProgressaLegal.terms) {
                    PGNavRow(title: "Terms of Service", subtitle: "What we expect from each other", systemImage: "doc.text")
                }
                AdChoicesRow()
            } header: { Text("Legal").pgHeader() }
            .pgRow()
            Section {
                Button("Sign out", role: .destructive) { app.signOut() }
                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
            }
            .pgPlainRow()
        }
        .pgScreen()
        .navigationTitle("Me")
        .checksAdChoices()
        .planDestinations()
        .task(id: app.session?.userId) { if let session = app.session { await model.configure(session: session) } }
        .onChange(of: selectedPhoto) { item in
            Task {
                guard let data = try? await item?.loadTransferable(type: Data.self),
                      let jpeg = resizedAvatarJPEG(data) else { return }
                await app.uploadAvatar(jpegData: jpeg)
                selectedPhoto = nil
            }
        }
        .confirmationDialog("Remove profile photo?", isPresented: $confirmingAvatarRemoval) {
            Button("Remove", role: .destructive) { Task { await app.removeAvatar() } }
        }
        .alert("Progressa", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK") { model.message = nil }
        } message: { Text(model.message ?? "") }
    }
}

private struct ProgressaProfileSettingsView: View {
    @EnvironmentObject private var app: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    @State private var fullName = ""
    @State private var handle = ""
    @State private var country = ""
    @State private var birthdate = Date.now
    @State private var height = ""
    @State private var units = "metric"
    @State private var sex = ""
    @State private var visibility = "private"
    @State private var confirmingDelete = false
    @State private var saving = false

    var body: some View {
        Form {
            Section {
                TextField("Full name", text: $fullName)
                TextField("Handle", text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Country code", text: $country).textInputAutocapitalization(.characters)
                DatePicker("Birthdate", selection: $birthdate, in: ...Date.now, displayedComponents: .date)
                TextField("Height (cm)", text: $height).keyboardType(.decimalPad)
                Picker("Sex", selection: $sex) {
                    Text("Not specified").tag(""); Text("Female").tag("female"); Text("Male").tag("male"); Text("Other").tag("other")
                }
            } header: { Text("Personal details").pgHeader() } footer: {
                Text("Height, age and sex are used for BMI and estimates.").foregroundStyle(PGColor.muted)
            }
            .pgRow()
            Section {
                Picker("Units", selection: $units) { Text("Metric").tag("metric"); Text("Imperial").tag("imperial") }
                    .pickerStyle(.segmented)
            } header: { Text("Units").pgHeader() } footer: {
                Text("Switching only changes how values are shown. Nothing you logged changes.").foregroundStyle(PGColor.muted)
            }
            .pgRow()
            Section {
                PGChoiceRow(title: "Public", subtitle: "Everyone can follow you and see your public posts", systemImage: "globe", isSelected: visibility == "public") { visibility = "public" }
                PGChoiceRow(title: "Private", subtitle: "You approve who follows you and sees your posts", systemImage: "lock", isSelected: visibility == "private") { visibility = "private" }
            } header: { Text("Privacy").pgHeader() }
            .pgRow()
            Section {
                Button("Delete account", role: .destructive) { confirmingDelete = true }
                    .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
            } footer: {
                Text("Deleting your account permanently removes your Progressa data." + (app.subscription.canManage ? " Your subscription does not stop by itself: cancel it first under Me, Manage subscription." : "")).foregroundStyle(PGColor.muted)
            }
            .pgPlainRow()
        }
        .pgScreen()
        .navigationTitle("Profile & account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Save") {
                Task {
                    guard let current = app.profile else { return }
                    saving = true
                    var value = current
                    value.fullName = fullName.trimmingCharacters(in: .whitespacesAndNewlines)
                    value.handle = handle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : handle
                    value.country = country.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    value.birthdate = birthdate
                    value.heightCm = routineProfileDouble(height)
                    value.unitSystem = units; value.sex = sex.isEmpty ? nil : sex; value.profileVisibility = visibility
                    let success = await app.saveProfileSettings(value)
                    saving = false
                    if success { dismiss() }
                }
            }
            .fontWeight(.semibold)
            .disabled(saving || country.trimmingCharacters(in: .whitespacesAndNewlines).count != 2)
        }
        .onAppear {
            guard let profile = app.profile else { return }
            fullName = profile.fullName ?? ""; handle = profile.handle ?? ""; country = profile.country ?? ""
            birthdate = profile.birthdate ?? .now; height = profile.heightCm.map { String($0) } ?? ""
            units = profile.unitSystem ?? "metric"; sex = profile.sex ?? ""; visibility = profile.profileVisibility ?? "private"
        }
        .confirmationDialog("Delete your account permanently?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { Task { if await app.deleteAccount() { dismiss() } } }
        } message: {
            Text("Progressa and Quantivita share this account. Everything in both apps is deleted for good: workouts, plans, measurements, health data and posts. Data in Apple Health stays.")
        }
    }
}

private func routineProfileDouble(_ value: String) -> Double? {
    Double(value.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: "."))
}

private func resizedAvatarJPEG(_ data: Data) -> Data? {
    guard let image = UIImage(data: data) else { return nil }
    let largest = max(image.size.width, image.size.height)
    let scale = min(900 / max(largest, 1), 1)
    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.85)
}

private struct SupplementsView: View {
    @ObservedObject var model: NutritionModel
    @State private var showingAdd = false
    @State private var name = ""

    var body: some View {
        List {
            if model.supplementsAreCached {
                Label("Offline copy", systemImage: "icloud.slash")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted).pgPlainRow()
            }
            Section {
                ForEach(model.supplements) { item in
                    NavigationLink { SupplementDetailView(model: model, supplement: item) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name).font(PGFont.headline()).foregroundStyle(PGColor.ink)
                            Text(subtitle(for: item)).font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                        .padding(.vertical, 6)
                    }
                    .swipeActions { Button("Delete", role: .destructive) { Task { await model.deleteSupplement(item) } } }
                }
            } header: { Text("Your supplements").pgHeader() } footer: {
                if !model.supplements.isEmpty {
                    Text("Swipe a supplement to the left to delete it.").foregroundStyle(PGColor.muted)
                }
            }
            .pgRow()
            Section {
                Button { showingAdd = true } label: { Label("Add supplement", systemImage: "plus") }
                    .buttonStyle(.pgPrimary)
            }
            .pgPlainRow()
        }
        .pgScreen()
        .navigationTitle("Supplements")
        .refreshable { await model.refreshSupplements() }
        .toolbar { Button { showingAdd = true } label: { Label("Add", systemImage: "plus") } }
        .alert("Add supplement", isPresented: $showingAdd) {
            TextField("Name", text: $name)
            Button("Add") { let value = name; name = ""; Task { _ = await model.addSupplement(name: value) } }
            Button("Cancel", role: .cancel) { name = "" }
        }
    }

    private func subtitle(for item: Supplement) -> String {
        let count = model.intakes[item.id]?.count ?? 0
        var parts = ["\(count) logged intake\(count == 1 ? "" : "s")"]
        if let prefs = model.preferences[item.id], prefs.reminderEnabled {
            parts.append(String(format: "reminder %02d:%02d", prefs.hour, prefs.minute))
        }
        return parts.joined(separator: ", ")
    }
}

private struct SupplementDetailView: View {
    @ObservedObject var model: NutritionModel
    let supplement: Supplement
    @State private var amount = 1.0
    @State private var showingPreferences = false

    var body: some View {
        List {
            Section {
                VStack(spacing: PGSpacing.lg) {
                    PGValueStepper(
                        label: "Log intake", value: $amount, unit: unitLabel,
                        step: supplement.unitKind == .count ? 1 : 0.5, range: 0.001...10000
                    )
                    Button("Log now") { Task { _ = await model.logIntake(supplement, displayedAmount: amount) } }
                        .buttonStyle(.pgPrimary)
                }
                .padding(.vertical, PGSpacing.sm)
            }
            .pgRow()
            Section {
                let history = model.intakes[supplement.id] ?? []
                if history.isEmpty {
                    Text("Nothing logged yet.").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                }
                ForEach(history) { intake in
                    HStack {
                        Text("\(intake.amountGrams.formatted(.number.precision(.fractionLength(0...3)))) g")
                            .font(PGFont.headline()).foregroundStyle(PGColor.ink)
                        Spacer()
                        Text(intake.takenAt.formatted(date: .abbreviated, time: .shortened))
                            .font(PGFont.caption()).foregroundStyle(PGColor.muted)
                    }
                    .swipeActions { Button("Delete", role: .destructive) { Task { await model.deleteIntake(intake) } } }
                }
            } header: { Text("History").pgHeader() }
            .pgRow()
        }
        .pgScreen()
        .navigationTitle(supplement.name)
        .toolbar {
            Button { showingPreferences = true } label: { Label("Preferences", systemImage: "bell.badge") }
        }
        .sheet(isPresented: $showingPreferences) { SupplementPreferencesView(model: model, supplement: supplement) }
    }

    private var unitLabel: String { supplement.unitKind == .count ? supplement.countUnit : supplement.massInputUnit }
}

private struct SupplementPreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var model: NutritionModel
    let supplement: Supplement
    @State private var value: SupplementPreferences
    @State private var time: Date

    init(model: NutritionModel, supplement: Supplement) {
        self.model = model; self.supplement = supplement
        let prefs = model.preferences[supplement.id] ?? .defaults(for: supplement.id); _value = State(initialValue: prefs)
        _time = State(initialValue: Calendar.current.date(from: DateComponents(hour: prefs.hour, minute: prefs.minute)) ?? .now)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: $value.keepStreak) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Keep streak")
                            Text("Turn off if you do not want a streak").font(PGFont.caption()).foregroundStyle(PGColor.muted)
                        }
                    }
                }
                .pgRow()
                Section {
                    Toggle("Reminder", isOn: $value.reminderEnabled)
                    if value.reminderEnabled {
                        Picker("Frequency", selection: $value.frequency) {
                            ForEach(SupplementReminderFrequency.allCases) { Text($0.rawValue.capitalized).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                        if value.frequency == .weekly {
                            Picker("Day", selection: $value.weekday) { ForEach(1...7, id: \.self) { Text(dayName($0)).tag($0) } }
                        }
                        if value.frequency == .custom {
                            ForEach(1...7, id: \.self) { day in Toggle(dayName(day), isOn: dayBinding(day)) }
                        }
                    }
                } header: { Text("Reminder").pgHeader() }
                .pgRow()
            }
            .pgScreen()
            .navigationTitle("Preferences")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            let parts = Calendar.current.dateComponents([.hour, .minute], from: time)
                            value.hour = parts.hour ?? 9; value.minute = parts.minute ?? 0
                            if await model.savePreferences(value, for: supplement) { dismiss() }
                        }
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func dayBinding(_ day: Int) -> Binding<Bool> {
        Binding(
            get: { value.weekdaysMask & (1 << (day - 1)) != 0 },
            set: { on in if on { value.weekdaysMask |= 1 << (day - 1) } else { value.weekdaysMask &= ~(1 << (day - 1)) } }
        )
    }
    private func dayName(_ day: Int) -> String { Calendar.current.weekdaySymbols[day % 7] }
}
