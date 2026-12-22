import SwiftUI

/// "You" tab, shared by Health and Training mode (docs/design/screens/You.dc.html).
/// The mockup's profile header shows a name + initial, but the account model
/// (SecureAccountStore.QuantivitaAccount) has no display name anywhere in this app — Sign
/// in with Apple's name is never captured — so this uses a generic icon instead of
/// inventing one, rather than fabricating "Bryan" from nothing.
/// Reset cached data / Delete account aren't in the mockup but are real, existing destructive
/// account actions (the old SettingsView, removed in Fase 6) that must stay reachable
/// somewhere, so they're kept below.
struct RDYouScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.colorScheme) private var systemColorScheme
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    @AppStorage("recordWithAppleWatch") private var recordWithAppleWatch = true
    @AppStorage("watchShowsControls") private var watchShowsControls = false
    @State private var editingProfile = false
    @State private var confirmReset = false
    @State private var confirmDelete = false
    @State private var showWatchRecordingExplainer = false
    @State private var showWatchSettings = false
    @State private var showMergeCenter = false

    var body: some View {
        ScrollView {
            VStack(spacing: RDSpacing.md) {
                profileCard
                RDSectionHeader(title: "Connections")
                connectionsCard
                RDSectionHeader(title: "Appearance")
                appearanceCard
                RDSectionHeader(title: "Health profile")
                healthProfileCard
                Text("Health data is cached on this device and synced only to your Quantivita account.")
                    .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    .padding(.horizontal, RDSpacing.xs)
                RDButton(title: "Sign out", style: .outline, size: .medium) { model.signOut() }
                VStack(spacing: RDSpacing.sm) {
                    Button("Reset cached data", role: .destructive) { confirmReset = true }
                    Button("Delete account", role: .destructive) { confirmDelete = true }
                }
                .font(RDFont.caption())
                .padding(.top, RDSpacing.xs)
            }
            .padding(.horizontal, RDSpacing.lg)
            .padding(.vertical, RDSpacing.md)
            .padding(.bottom, 130)
            .rdReportScrollOffset()
        }
        .coordinateSpace(name: "rdScroll")
        .background(RDColor.background)
        .sheet(isPresented: $editingProfile) { RDHealthProfileEditorScreen() }
        .sheet(isPresented: $showWatchSettings) { RDAppleWatchSettingsScreen() }
        .confirmationDialog("Reset cached data?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Reset", role: .destructive) { Task { await model.resetLocalData() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This clears the on-device cache and re-reads everything from Apple Health.") }
        .confirmationDialog("Delete account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { Task { await model.deleteAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This permanently deletes your Quantivita account and all data on the server and this device. This cannot be undone.") }
        .alert("Apple Watch recording", isPresented: $showWatchRecordingExplainer) {
            Button("Continue") { Task { await model.authorizeHealth() } }
            Button("Not now", role: .cancel) { recordWithAppleWatch = false }
        } message: { Text("So your Quantivita workouts show up in Apple Fitness and count towards your rings.") }
    }

    private var profileCard: some View {
        RDCard {
            HStack(spacing: RDSpacing.md) {
                ZStack {
                    Circle().fill(RDColor.primary)
                    Image(systemName: "person.fill").foregroundStyle(RDColor.onPrimary)
                }.frame(width: 56, height: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(measurement(model.summary.bodyMassKg, unit: "kg") + " · " + measurement(model.summary.heightCm, unit: "cm") + " · " + measurement(model.summary.bodyFatPercent, unit: "% body fat"))
                        .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
                Spacer()
                Button("Edit") { editingProfile = true }
                    .font(RDFont.bodyBold()).foregroundStyle(RDColor.primaryTintText)
                    .padding(.horizontal, RDSpacing.md).frame(height: 36)
                    .background(RDColor.primaryTint, in: RoundedRectangle(cornerRadius: RDRadius.chip, style: .continuous))
            }
        }
    }

    private func measurement(_ value: Double, unit: String) -> String {
        value > 0 ? "\(value.formatted(.number.precision(.fractionLength(0...1)))) \(unit)" : "No data"
    }

    private var connectionsCard: some View {
        RDListCard {
            connectionRow(
                title: "Apple Health", icon: "heart.fill", tint: RDColor.health, tintBackground: RDColor.healthTint,
                status: model.healthConnectionLabel, statusColor: model.healthConnectionLabel == "Data available" ? RDColor.success : RDColor.muted
            ) { Task { await model.authorizeHealth() } }
            RDRowDivider()
            Toggle(isOn: $recordWithAppleWatch) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Record with Apple Watch").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(recordWithAppleWatch ? "Starts your watch automatically when you start a workout" : "Start your own workout on your watch and link it to the training afterwards").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .tint(RDColor.primary)
            .padding(.horizontal, RDSpacing.lg).padding(.vertical, RDSpacing.sm)
            // Just-in-time permission ask (Deel B Randgevallen): only needed the first time
            // this is turned on before Health access has ever been granted — once it has
            // (healthConnectionLabel is no longer "Not connected"), flipping this is a no-op
            // for permissions, so no explainer is shown.
            .onChange(of: recordWithAppleWatch) { _, isOn in
                guard isOn, model.healthConnectionLabel == "Not connected" else { return }
                showWatchRecordingExplainer = true
            }
            if recordWithAppleWatch {
                RDRowDivider()
                Toggle(isOn: $watchShowsControls) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Control from Apple Watch").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                        Text(watchShowsControls ? "Your watch shows the workout with its own buttons" : "Your watch records silently; you control everything on your iPhone").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                    }
                }
                .tint(RDColor.primary)
                .padding(.horizontal, RDSpacing.lg).padding(.vertical, RDSpacing.sm)
            }
            RDRowDivider()
            connectionRow(
                title: "Apple Watch", icon: "applewatch", tint: RDColor.health, tintBackground: RDColor.healthTint,
                status: "Weight unit, Crown step, rest timer & haptics", statusColor: RDColor.muted, chevron: true
            ) { showWatchSettings = true }
            RDRowDivider()
            Toggle(isOn: Binding(
                get: { model.planLibrary.assistantMaySchedule ?? false },
                set: { model.setAssistantMaySchedule($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Assistant may schedule reviewed plans").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text("Lets Claude or ChatGPT put a plan you've reviewed straight on your calendar, instead of asking first").font(RDFont.caption()).foregroundStyle(RDColor.muted)
                }
            }
            .tint(RDColor.mcp)
            .padding(.horizontal, RDSpacing.lg).padding(.vertical, RDSpacing.sm)
            RDRowDivider()
            HStack {
                connectionRow(
                    title: "Progressa", icon: "figure.strengthtraining.traditional", tint: RDColor.progressa, tintBackground: RDColor.progressaTint,
                    status: model.progressaShared ? "Part of your account" : (model.progressaConnected ? "Connected" : "Not connected"),
                    statusColor: model.progressaConnected ? RDColor.success : RDColor.muted
                ) {}
                if !model.progressaShared {
                    Button(model.progressaConnected ? "Disconnect" : "Connect") {
                        Task { if model.progressaConnected { await model.disconnectProgressa() } else { await model.connectProgressa() } }
                    }
                    .font(RDFont.caption()).padding(.trailing, RDSpacing.lg)
                }
            }
            RDRowDivider()
            HStack {
                connectionRow(
                    title: "Strava", icon: "figure.run", tint: RDColor.strava, tintBackground: RDColor.stravaTint,
                    status: model.stravaConnected ? "Connected" : "Not connected", statusColor: model.stravaConnected ? RDColor.success : RDColor.muted
                ) {}
                Button(model.stravaConnected ? "Disconnect" : "Connect") {
                    Task { if model.stravaConnected { await model.disconnectStrava() } else { await model.connectStrava() } }
                }
                .font(RDFont.caption()).padding(.trailing, RDSpacing.lg)
            }
            RDRowDivider()
            Text("Want your workouts on Strava? Turn on Apple Health in the Strava app – your Quantivita workouts sync from there.")
                .font(RDFont.caption()).foregroundStyle(RDColor.muted)
                .padding(.horizontal, RDSpacing.lg).padding(.vertical, RDSpacing.sm)
            RDRowDivider()
            connectionRow(
                title: "Merge Center", icon: "arrow.triangle.merge", tint: RDColor.primaryText, tintBackground: RDColor.primaryTint,
                status: "", statusColor: RDColor.muted, chevron: true
            ) { showMergeCenter = true }
        }
        .sheet(isPresented: $showMergeCenter) { RDMergeCenterScreen() }
    }

    private func connectionRow(
        title: String, icon: String, tint: Color, tintBackground: Color,
        status: String, statusColor: Color, chevron: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: RDSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tintBackground)
                    Image(systemName: icon).font(RDFont.sized(15)).foregroundStyle(tint)
                }.frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Text(status).font(RDFont.caption()).foregroundStyle(statusColor)
                }
                Spacer()
                if chevron { Image(systemName: "chevron.right").font(.caption).foregroundStyle(RDColor.muted) }
            }
            .padding(.horizontal, RDSpacing.lg).frame(minHeight: 60)
        }
        .buttonStyle(.plain)
    }

    private var appearanceCard: some View {
        RDCard {
            RDSegmentedControl(options: [(value: "system", title: "System"), (value: "light", title: "Light"), (value: "dark", title: "Dark")], selection: $appearanceMode)
        }
    }

    private var healthProfileCard: some View {
        RDListCard {
            profileRow("Date of birth", value: birthDateLabel)
            RDRowDivider()
            profileRow("Biological sex", value: biologicalSexLabel)
            RDRowDivider()
            NavigationLink { RDWeightHistoryScreen() } label: {
                HStack {
                    Text("Weight history").font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(RDColor.muted)
                }.padding(.horizontal, RDSpacing.lg).frame(minHeight: 50)
            }
        }
    }

    private func profileRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title).font(RDFont.bodyBold()).foregroundStyle(RDColor.ink)
            Spacer()
            Text(value).font(RDFont.body()).foregroundStyle(RDColor.muted)
        }.padding(.horizontal, RDSpacing.lg).frame(minHeight: 50)
    }

    private var birthDateLabel: String {
        guard model.summary.birthYear > 0 else { return "No data" }
        return String(format: "%04d-%02d-%02d", model.summary.birthYear, model.summary.birthMonth, model.summary.birthDay)
    }

    private var biologicalSexLabel: String {
        switch model.summary.biologicalSex {
        case 1: return "Female"
        case 2: return "Male"
        case 3: return "Other"
        default: return "Not set"
        }
    }
}
