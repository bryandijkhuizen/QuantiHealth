import SwiftUI

/// Placeholder screen for the watch companion app, scaffolded in Fase 1 of the
/// HealthKit live-workout feature. The real HKWorkoutSession/HKLiveWorkoutBuilder
/// wiring (start from iPhone, live heart rate/kcal, pause/resume/end) lands in Fase 2.
struct WatchWorkoutView: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("00:00")
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                .monospacedDigit()
            HStack(spacing: 16) {
                Label("-- bpm", systemImage: "heart.fill")
                Label("-- kcal", systemImage: "flame.fill")
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            Spacer()
            HStack(spacing: 12) {
                Button("Pause") {}
                    .disabled(true)
                Button("End") {}
                    .disabled(true)
                    .tint(.red)
            }
        }
        .padding()
    }
}

#Preview {
    WatchWorkoutView()
}
