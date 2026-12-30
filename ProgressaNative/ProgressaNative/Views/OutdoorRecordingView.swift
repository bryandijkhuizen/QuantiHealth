import MapKit
import SwiftUI

/// Recording a run, walk, ride or hike. Closing it with the arrow leaves the recording running.
struct OutdoorRecordingView: View {
    @EnvironmentObject private var model: ProgressaModel
    @Environment(\.pgAccent) private var accent
    @ObservedObject var outdoor: OutdoorSession
    @ObservedObject var heartRate: LiveHeartRate
    @State private var confirmingFinish = false
    @State private var confirmingDiscard = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                RecordingMap(segments: outdoor.track?.segments ?? [], isActive: outdoor.isActive).ignoresSafeArea(edges: .top)
                HStack(spacing: PGSpacing.sm) {
                    Button { outdoor.isPresented = false } label: { Image(systemName: outdoor.isActive ? "chevron.down" : "xmark") }
                        .buttonStyle(.pgRound).accessibilityLabel(outdoor.isActive ? "Minimise, keep recording" : "Close")
                    Spacer()
                    if outdoor.isActive {
                        heartRateChip
                        if outdoor.phase == .recording { gpsChip }
                    }
                }.padding(.horizontal, PGSpacing.lg).padding(.top, PGSpacing.sm)
            }
            .frame(minHeight: 140)
            panel
        }
        .background(PGColor.background.ignoresSafeArea())
        .task {
            #if DEBUG
            if LiveWorkoutPreview.isActive { return }
            #endif
            await model.prepareRecordingAuthorization()
            model.live.restartHeartRate()
        }
        .confirmationDialog("Finish this workout?", isPresented: $confirmingFinish, titleVisibility: .visible) {
            Button("Finish and save") { Task { await model.live.finishOutdoor() } }
            Button("Discard recording", role: .destructive) { confirmingDiscard = true }
        }
        .alert("Discard this recording?", isPresented: $confirmingDiscard) {
            Button("Discard", role: .destructive) { model.live.discardOutdoor() }
            Button("Keep", role: .cancel) {}
        } message: { Text("The time, distance and route are deleted.") }
    }

    private var panel: some View {
        VStack(spacing: PGSpacing.lg) {
            if let target = outdoor.target {
                Label(target, systemImage: "target").font(PGFont.headline()).foregroundStyle(PGColor.ink).multilineTextAlignment(.center)
            }
            if let track = outdoor.track {
                TimelineView(.periodic(from: track.startedAt, by: 1)) { context in stats(track, now: context.date) }
                if !track.splits.isEmpty { splits(track) }
            } else {
                Picker("Activity", selection: $outdoor.activity) {
                    ForEach(RecordingActivity.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented)
                Text("Recording goes on with your screen off or in another app.")
                    .font(PGFont.caption()).foregroundStyle(PGColor.muted).multilineTextAlignment(.center)
            }
            if outdoor.permissionDenied {
                VStack(spacing: PGSpacing.sm) {
                    Text("Location access is off, so only time is recorded.").font(PGFont.caption()).foregroundStyle(PGColor.warning)
                    Button("Open Settings") { URL(string: UIApplication.openSettingsURLString).map { UIApplication.shared.open($0) } }.buttonStyle(.pgSecondary)
                }
            }
            if let problem = outdoor.saveProblem { saveProblem(problem) } else { controls }
        }
        .padding(PGSpacing.lg)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity)
        .background(PGColor.surface)
    }

    private func stats(_ track: OutdoorTrack, now: Date) -> some View {
        VStack(spacing: PGSpacing.md) {
            VStack(spacing: 2) {
                Text(OutdoorTrack.timeText(track.elapsed(at: now))).font(PGFont.display(52)).monospacedDigit()
                    .foregroundStyle(outdoor.phase == .paused ? PGColor.muted : PGColor.ink)
                Text(outdoor.phase == .paused ? "Paused" : "Time").font(PGFont.caption()).foregroundStyle(outdoor.phase == .paused ? PGColor.warning : PGColor.muted)
            }.accessibilityElement(children: .combine)
            HStack {
                PGStat(label: "Distance", value: String(format: "%.2f", track.distanceMeters / 1_000), unit: "km")
                if outdoor.activity == .cycle {
                    PGStat(label: "Average speed", value: track.kilometersPerHour(at: now).map { String(format: "%.1f", $0) } ?? "–", unit: "km/h")
                } else {
                    PGStat(label: "Average pace", value: OutdoorTrack.paceText(track.secondsPerKilometer(at: now)), unit: "/km")
                }
            }
        }
    }

    private func splits(_ track: OutdoorTrack) -> some View {
        VStack(alignment: .leading, spacing: PGSpacing.sm) {
            PGSectionLabel("Time per km")
            ForEach(track.splits.suffix(3).reversed()) { split in
                HStack {
                    Text("km \(split.kilometer)").foregroundStyle(PGColor.muted)
                    Spacer()
                    Text(OutdoorTrack.timeText(split.seconds)).font(PGFont.display(16)).monospacedDigit().foregroundStyle(PGColor.ink)
                }.font(PGFont.caption()).accessibilityElement(children: .combine)
            }
        }
    }

    @ViewBuilder private var controls: some View {
        switch outdoor.phase {
        case .idle:
            Button { outdoor.start() } label: { Label("Start", systemImage: "record.circle") }.buttonStyle(.pgPrimary)
        case .recording:
            HStack(spacing: PGSpacing.md) {
                Button { outdoor.pause() } label: { tall("Pause", "pause.fill") }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                finishButton
            }
        case .paused:
            HStack(spacing: PGSpacing.md) {
                Button { outdoor.resume() } label: { tall("Resume", "play.fill") }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                finishButton
            }
        case .saving:
            ProgressView("Saving…").frame(minHeight: PGMetrics.primaryButtonHeight)
        }
    }

    private var finishButton: some View {
        Button { confirmingFinish = true } label: { Label("Finish", systemImage: "stop.fill") }.buttonStyle(.pgPrimary)
    }

    private func tall(_ title: String, _ icon: String) -> some View {
        Label(title, systemImage: icon).frame(minHeight: PGMetrics.primaryButtonHeight)
    }

    private func saveProblem(_ text: String) -> some View {
        VStack(spacing: PGSpacing.sm) {
            Text(text).font(PGFont.caption()).foregroundStyle(PGColor.danger).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text("Your recording is still here.").font(PGFont.captionBold()).foregroundStyle(PGColor.ink)
            Button("Try again") { Task { await model.live.finishOutdoor() } }.buttonStyle(.pgPrimary)
            Button("Save in Progressa only, without route") { Task { await model.live.finishOutdoor(inHealth: false) } }
                .buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
            HStack(spacing: PGSpacing.sm) {
                Button("Resume") { outdoor.resume() }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true))
                Button("Discard") { confirmingDiscard = true }.buttonStyle(PGSecondaryButtonStyle(fullWidth: true, role: .destructive))
            }
        }
    }

    private var gpsChip: some View {
        let (text, color): (String, Color)
        switch outdoor.track?.gps ?? .none {
        case .none: (text, color) = ("No GPS", PGColor.danger)
        case .weak: (text, color) = ("Weak GPS", PGColor.warning)
        case .strong: (text, color) = ("GPS", PGColor.success)
        }
        return chip(text, "location.fill", color)
    }

    private var heartRateChip: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            if let bpm = heartRate.reading?.current(at: context.date) {
                chip("\(bpm) bpm", "heart.fill", PGColor.heart).accessibilityLabel("Heart rate \(bpm)")
            }
        }
    }

    private func chip(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon).font(PGFont.captionBold()).foregroundStyle(color).monospacedDigit()
            .padding(.horizontal, PGSpacing.md).frame(height: 36).background(PGColor.surface, in: Capsule())
    }
}

/// The user's position and the route so far (SwiftUI's own map draws no lines on iOS 16).
private struct RecordingMap: UIViewRepresentable {
    let segments: [[CLLocation]]
    let isActive: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        map.setUserTrackingMode(.follow, animated: false)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let count = segments.reduce(0) { $0 + $1.count }
        guard count != context.coordinator.count else { return }
        context.coordinator.count = count
        map.removeOverlays(map.overlays)
        for segment in segments where segment.count > 1 {
            map.addOverlay(MKPolyline(coordinates: segment.map(\.coordinate), count: segment.count))
        }
        // Without a position of its own (location off, preview) the map follows the route.
        if map.userLocation.location == nil, let last = segments.last?.last {
            map.setRegion(MKCoordinateRegion(center: last.coordinate, latitudinalMeters: 1_500, longitudinalMeters: 1_500), animated: false)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var count = 0
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let renderer = MKPolylineRenderer(polyline: line)
            renderer.strokeColor = .systemOrange
            renderer.lineWidth = 5
            return renderer
        }
    }
}
