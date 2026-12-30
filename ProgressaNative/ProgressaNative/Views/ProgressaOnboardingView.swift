import SwiftUI

struct ProgressaOnboardingView: View {
    @EnvironmentObject private var model: ProgressaModel
    @State private var fullName = ""
    @State private var country = ""
    @State private var birthdate: Date?
    @State private var showingBirthdate = false
    @State private var candidateBirthdate = Calendar.current.date(byAdding: .year, value: -25, to: .now)!

    private var countries: [(code: String, name: String)] {
        Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 }.compactMap { code in
            Locale.current.localizedString(forRegionCode: code).map { (code, $0) }
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var canContinue: Bool {
        let nameValid = model.session?.isAppleUser == true || !fullName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return nameValid && country.count == 2 && birthdate.map { ProgressaLegal.isOldEnough($0) } == true
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: PGSpacing.sm) {
                        Text("About you").font(PGFont.largeTitle()).foregroundStyle(PGColor.ink)
                        Text("We need these before you start. Your country and birthdate help Progressa personalize units and recommendations.")
                            .font(PGFont.body()).foregroundStyle(PGColor.muted)
                    }
                }
                .pgPlainRow()
                Section {
                    TextField(model.session?.isAppleUser == true ? "Full name (optional)" : "Full name", text: $fullName)
                        .textContentType(.name)
                    Picker("Country", selection: $country) {
                        Text("Select country").tag("")
                        ForEach(countries, id: \.code) { item in
                            Text(item.name).tag(item.code)
                        }
                    }
                    Button {
                        candidateBirthdate = birthdate.map { min($0, ProgressaLegal.latestBirthdate()) } ?? Calendar.current.date(byAdding: .year, value: -25, to: .now)!
                        showingBirthdate = true
                    } label: {
                        LabeledContent("Birthdate", value: birthdate?.formatted(date: .numeric, time: .omitted) ?? "Select")
                    }
                } header: { Text("Personal details").pgHeader() } footer: {
                    Text("Your birthdate is used for estimates and is not shown on your profile. New profiles are private: you approve who follows you. You can change this later under Me.").foregroundStyle(PGColor.muted)
                }
                .pgRow()
                Section {
                    Button {
                        guard let birthdate else { return }
                        Task { await model.saveProfile(fullName: fullName, country: country, birthdate: birthdate) }
                    } label: {
                        if model.isLoading { ProgressView().tint(PGColor.onAccent) }
                        else { Text("Continue") }
                    }
                    .buttonStyle(.pgPrimary)
                    .disabled(!canContinue || model.isLoading)
                    Button("Sign out", role: .destructive) { model.signOut() }
                        .buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
                }
                .pgPlainRow()
            }
            .pgScreen()
            .navigationTitle("Personal details")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .task {
                guard fullName.isEmpty, country.isEmpty, birthdate == nil else { return }
                fullName = model.profile?.fullName ?? ""
                country = model.profile?.country?.uppercased() ?? ""
                birthdate = model.profile?.birthdate
            }
            .sheet(isPresented: $showingBirthdate) {
                NavigationStack {
                    DatePicker(
                        "Birthdate", selection: $candidateBirthdate,
                        in: Calendar.current.date(from: DateComponents(year: 1900, month: 1, day: 1))!...ProgressaLegal.latestBirthdate(),
                        displayedComponents: .date
                    )
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Select birthdate")
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showingBirthdate = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { birthdate = candidateBirthdate; showingBirthdate = false }
                        }
                    }
                }
                .presentationDetents([.medium])
            }
        }
    }
}
