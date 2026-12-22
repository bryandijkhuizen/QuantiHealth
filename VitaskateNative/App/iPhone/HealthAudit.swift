import HealthKit
import SwiftUI
import VitaskateKit

/// Leest terug wat er van een sessie in Apple Gezondheid staat. Voor de tests in hoofdstuk 11.
struct HealthAudit {
    var workouts = 0
    var lines: [(String, String)] = []

    @MainActor
    static func run(_ h: RecordingHeader, duration: Double) async throws -> HealthAudit {
        try await WorkoutSaver.requestAccess()
        let store = WorkoutSaver.store
        func samples(_ t: HKSampleType, _ p: NSPredicate) async throws -> [HKSample] {
            try await HKSampleQueryDescriptor(predicates: [.sample(type: t, predicate: p)], sortDescriptors: []).result(for: store)
        }
        var a = HealthAudit()
        let byID = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, operatorType: .equalTo,
                                               value: WorkoutPlan.syncID(for: h.id))
        let found = try await samples(.workoutType(), byID).compactMap { $0 as? HKWorkout }
        a.workouts = found.count
        // Alle schaatstrainingen in dit tijdvak, ook van andere apps: zo valt een dubbele op.
        let span = HKQuery.predicateForSamples(withStart: h.start, end: h.start.addingTimeInterval(duration))
        let around = try await samples(.workoutType(), span).count
        a.lines = [("Trainingen van deze sessie", "\(found.count)"), ("Alle trainingen in dit tijdvak", "\(around)")]
        guard let w = found.first else { return a }

        let own = HKQuery.predicateForObjects(from: w)
        let hr = try await samples(WorkoutSaver.heartRate, own).count
        let routes = try await samples(HKSeriesType.workoutRoute(), own)
        let allRoutes = try await samples(HKSeriesType.workoutRoute(), span).count
        let bpm = HKUnit.count().unitDivided(by: .minute())
        func n(_ v: Double?, _ unit: String) -> String { v.map { "\(Int($0.rounded())) \(unit)" } ?? "geen" }
        a.lines += [
            ("Binnen", (w.metadata?[HKMetadataKeyIndoorWorkout] as? Bool).map { $0 ? "ja" : "nee" } ?? "onbekend"),
            ("Trainingstijd", Format.clock(w.duration)),
            ("Afstand", n(w.statistics(for: WorkoutSaver.distance)?.sumQuantity()?.doubleValue(for: .meter()), "m")),
            ("Energie", n(w.statistics(for: WorkoutSaver.energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()), "kcal")),
            ("Hartslag gemiddeld", n(w.statistics(for: WorkoutSaver.heartRate)?.averageQuantity()?.doubleValue(for: bpm), "slagen")),
            ("Hartslagmetingen", "\(hr)"),
            ("Rondes", "\((w.workoutEvents ?? []).filter { $0.type == .lap }.count)"),
            ("Tussentijden", "\((w.workoutEvents ?? []).filter { $0.type == .segment }.count)"),
            ("Routepunten", "\(routes.compactMap { ($0 as? HKWorkoutRoute)?.count }.reduce(0, +))"),
            ("Routes in dit tijdvak", "\(allRoutes)"),
            ("Bron", w.sourceRevision.source.name + (w.sourceRevision.productType.map { ", " + $0 } ?? "")),
        ]
        return a
    }
}

struct HealthAuditSection: View {
    let header: RecordingHeader
    let duration: Double
    @State private var audit: HealthAudit?
    @State private var error: String?
    var body: some View {
        Section("Controle") {
            Button("Lees terug uit Gezondheid") {
                Task {
                    do { audit = try await HealthAudit.run(header, duration: duration); error = nil }
                    catch { self.error = error.localizedDescription }
                }
            }
            if let error { Text(error).foregroundStyle(Color.warn) }
            ForEach(audit?.lines ?? [], id: \.0) { LabeledContent($0.0, value: $0.1).monospacedDigit() }
        }
    }
}
