import SwiftUI
import MapKit
import UIKit

/// Static GPS route map (polyline + start/finish pins) used in post cards and workout detail.
struct RouteMapView: View {
    let coordinates: [CLLocationCoordinate2D]
    var height: CGFloat = 150

    var body: some View {
        RouteMap(coordinates: coordinates)
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .allowsHitTesting(false)
    }
}

/// MKMapView wrapper so the route renders on iOS 16 (SwiftUI Map polylines are iOS 17+).
private struct RouteMap: UIViewRepresentable {
    let coordinates: [CLLocationCoordinate2D]

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isUserInteractionEnabled = false
        map.pointOfInterestFilter = .excludingAll
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        guard coordinates.count > 1 else { return }
        let polyline = MKPolyline(coordinates: coordinates, count: coordinates.count)
        map.addOverlay(polyline)
        if let first = coordinates.first {
            let start = MKPointAnnotation(); start.coordinate = first; start.title = "Start"
            map.addAnnotation(start)
        }
        if let last = coordinates.last {
            let finish = MKPointAnnotation(); finish.coordinate = last; finish.title = "Finish"
            map.addAnnotation(finish)
        }
        map.setVisibleMapRect(
            polyline.boundingMapRect,
            edgePadding: UIEdgeInsets(top: 24, left: 24, bottom: 24, right: 24),
            animated: false
        )
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let polyline = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: polyline)
            renderer.strokeColor = .systemOrange
            renderer.lineWidth = 4
            return renderer
        }
    }
}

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
                        let metrics = [
                            session.calories.map { "\(Int($0)) kcal" },
                            session.distanceMeters.map { String(format: "%.2f km", $0 / 1_000) },
                        ].compactMap { $0 }.joined(separator: " · ")
                        if !metrics.isEmpty { Text(metrics).font(PGFont.caption()).foregroundStyle(PGColor.muted) }
                    }
                }
            }
}
            .overlay {
                if model.isLoadingHealth { ProgressView() }
                else if model.healthSessions.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "heart.text.square").font(.largeTitle)
                        Text("No Apple Health workouts found").font(PGFont.headline())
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
    @EnvironmentObject private var model: ProgressaModel
    @State private var route: [CLLocationCoordinate2D] = []

    var body: some View {
        Section("Apple Health") {
            Label(value.activityType, systemImage: "heart.fill").foregroundStyle(PGColor.danger)
            LabeledContent("Time", value: "\(value.start.formatted(date: .omitted, time: .shortened))–\(value.end.formatted(date: .omitted, time: .shortened))")
            if let heartRate = value.averageHeartRate { LabeledContent("Average heart rate", value: "\(Int(heartRate)) bpm") }
            if let maximum = value.maxHeartRate { LabeledContent("Maximum heart rate", value: "\(Int(maximum)) bpm") }
            if let calories = value.calories { LabeledContent("Active energy", value: "\(Int(calories)) kcal") }
            if let distance = value.distanceMeters { LabeledContent("Distance", value: String(format: "%.2f km", distance / 1_000)) }
            LabeledContent("Duration", value: "\(value.durationSeconds / 60) min")
            if !route.isEmpty {
                RouteMapView(coordinates: route).listRowInsets(EdgeInsets())
            }
        }
        .task(id: value.workoutId) { route = await model.healthRoute(for: value) }
    }
}
