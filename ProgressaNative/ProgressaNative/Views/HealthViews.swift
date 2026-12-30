import SwiftUI

struct ProgressaHealthSessionPicker: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.dismiss) private var dismiss
    let around: Date
    let title: String
    let selection: (ProgressaHealthSession) async -> Bool

    var body: some View {
        NavigationStack {
            PGList { ForEach(model.healthSessions) { session in
                Button {
                    Task { if await selection(session) { dismiss() } }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.activityType).font(PGFont.headline()).foregroundStyle(.primary)
                        Text("\(session.start.formatted(date: .abbreviated, time: .shortened)) · \(duration(session.durationSeconds))")
                            .foregroundStyle(PGColor.muted)
                        if let calories = session.calories { Text("\(Int(calories)) kcal").font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                    }
                }
            }
}
            .overlay {
                if model.isLoadingHealth { ProgressView() }
                else if model.healthSessions.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "heart.text.square").font(.largeTitle)
                        Text("No strength workouts found in Apple Health").font(PGFont.headline()).multilineTextAlignment(.center)
                        Text("Try a date closer to the workout.").foregroundStyle(PGColor.muted)
                    }
                }
            }
            .navigationTitle(title)
            .toolbar { Button("Cancel") { dismiss() } }
            .task { await model.browseHealthSessions(around: around) }
        }
    }

    private func duration(_ seconds: Int) -> String {
        let hours = seconds / 3_600, minutes = (seconds % 3_600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }
}

struct ProgressaHealthMetadataSection: View {
    let value: ProgressaHealthMetadata

    var body: some View {
        Section("Apple Health") {
            Label(value.activityType, systemImage: "heart.fill").foregroundStyle(PGColor.danger)
            LabeledContent("Time", value: "\(value.start.formatted(date: .omitted, time: .shortened))–\(value.end.formatted(date: .omitted, time: .shortened))")
            if let heartRate = value.averageHeartRate { LabeledContent("Average heart rate", value: "\(Int(heartRate)) bpm") }
            if let maximum = value.maxHeartRate { LabeledContent("Maximum heart rate", value: "\(Int(maximum)) bpm") }
            if let calories = value.calories { LabeledContent("Active energy", value: "\(Int(calories)) kcal") }
            LabeledContent("Duration", value: "\(value.durationSeconds / 60) min")
        }
    }
}
