import MapKit
import SwiftUI

/// Live outdoor recording (dec11 handoff part 4, screen 37): map + blue dot + GPS strength
/// + Lap/Pause/Finish. Pushed from RDTrainingTodayScreen's Start picker, reachable again via
/// outdoorResumeCard while minimized — the chevron-down just pops this screen, it never
/// stops the recording (ActiveOutdoorSession lives above this screen, at RDAppShell level).
///
/// Known scope cut: "Lap" has nothing to attach a manual split to yet (post-hoc splits come
/// from the saved route via HealthKitService.routeSplits), so it's shown disabled rather
/// than faked — same pattern as RDTrainingTodayScreen's "From sequence".
struct RDLiveOutdoorScreen: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ActiveOutdoorSession
    /// Live heart rate from the Apple Watch recording alongside (silent by default).
    @ObservedObject private var watch = PhoneWorkoutMirroringService.shared
    @Binding var path: NavigationPath

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var isSaving = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $cameraPosition) {
                if session.route.count > 1 {
                    MapPolyline(coordinates: session.route).stroke(.white, lineWidth: 6)
                    MapPolyline(coordinates: session.route).stroke(RDOutdoorActivityDetailScreen.routeColor, lineWidth: 4)
                }
                if let current = session.route.last {
                    Annotation("", coordinate: current) {
                        Circle().fill(RDColor.primary).frame(width: 16, height: 16).overlay(Circle().stroke(.white, lineWidth: 3))
                    }
                }
            }
            .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
            .ignoresSafeArea(edges: .top)
            .onChange(of: session.route.count) { _, _ in
                guard let last = session.route.last else { return }
                cameraPosition = .region(MKCoordinateRegion(center: last, latitudinalMeters: 500, longitudinalMeters: 500))
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomPanel
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .alert("Can't record your route", isPresented: .constant(session.error != nil)) {
            Button("OK") { session.error = nil }
        } message: {
            Text(session.error ?? "")
        }
    }

    private var topBar: some View {
        HStack {
            Button { path.removeLast() } label: {
                Image(systemName: "chevron.down").font(RDFont.sized(16, .semibold)).foregroundStyle(RDColor.ink)
                    .frame(width: 44, height: 44).background(RDColor.surface, in: Circle()).shadow(color: .black.opacity(0.15), radius: 4, y: 2)
            }
            Spacer()
            if watch.isRecordingOnWatch {
                heartRateIndicator
            }
            gpsIndicator
        }
        .padding(.horizontal, RDSpacing.lg)
        .padding(.top, RDSpacing.sm)
    }

    private var gpsIndicator: some View {
        HStack(spacing: 4) {
            Image(systemName: "location.fill").font(RDFont.sized(11))
            Text(gpsLabel).font(RDFont.captionBold())
        }
        .foregroundStyle(gpsColor)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RDColor.surface, in: Capsule())
        .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
    }

    private var heartRateIndicator: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill").font(RDFont.sized(11))
            Text(watch.currentHeartRateBpm.map { "\(Int($0.rounded()))" } ?? "--").font(RDFont.captionBold()).monospacedDigit()
        }
        .foregroundStyle(RDColor.destructive)
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(RDColor.surface, in: Capsule())
        .shadow(color: .black.opacity(0.1), radius: 3, y: 1)
        .accessibilityLabel(watch.currentHeartRateBpm.map { "Heart rate \(Int($0.rounded())) beats per minute" } ?? "Heart rate not available yet")
    }

    private var gpsLabel: String {
        switch session.gpsSignal {
        case .none: return "No GPS"
        case .weak: return "Weak GPS"
        case .strong: return "GPS"
        }
    }

    private var gpsColor: Color {
        switch session.gpsSignal {
        case .none: return RDColor.destructive
        case .weak: return RDColor.warningText
        case .strong: return RDColor.success
        }
    }

    private var bottomPanel: some View {
        VStack(spacing: RDSpacing.md) {
            HStack {
                statColumn(value: formattedElapsed, label: "Time")
                statColumn(value: String(format: "%.2f", session.distanceMeters / 1000), label: "km")
                statColumn(value: paceOrSpeed, label: session.activityKind == .cycling ? "km/h" : "/km")
            }
            HStack(spacing: RDSpacing.sm) {
                RDButton(title: "Lap", systemImage: "flag", style: .outline, size: .medium, fillWidth: true) {}
                    .disabled(true)
                RDButton(title: session.isPaused ? "Resume" : "Pause", systemImage: session.isPaused ? "play.fill" : "pause.fill", style: .outline, size: .medium, fillWidth: true) {
                    session.isPaused ? session.resume() : session.pause()
                }
                RDButton(title: "Finish", systemImage: "checkmark", style: .primary, size: .medium, fillWidth: true, isLoading: isSaving) {
                    Task { await finish() }
                }
            }
        }
        .padding(RDSpacing.lg)
        .background(RDColor.background, in: RoundedRectangle(cornerRadius: RDRadius.card, style: .continuous))
        .padding(.horizontal, RDSpacing.lg)
        .padding(.bottom, RDSpacing.lg)
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(RDFont.title()).foregroundStyle(RDColor.ink)
            Text(label).font(RDFont.caption()).foregroundStyle(RDColor.muted)
        }
        .frame(maxWidth: .infinity)
    }

    private var formattedElapsed: String {
        let seconds = Int(session.elapsedSeconds)
        return String(format: "%d:%02d:%02d", seconds / 3600, (seconds % 3600) / 60, seconds % 60)
    }

    private var paceOrSpeed: String {
        if session.activityKind == .cycling {
            let speed = OutdoorActivityMetrics.speedKmh(distanceMeters: session.distanceMeters, durationSeconds: session.elapsedSeconds)
            return speed.map { String(format: "%.1f", $0) } ?? "—"
        }
        let pace = OutdoorActivityMetrics.paceSecondsPerKm(distanceMeters: session.distanceMeters, durationSeconds: session.elapsedSeconds)
        return pace.map { OutdoorActivityMetrics.formatPace(secondsPerKm: $0) } ?? "—"
    }

    private func finish() async {
        isSaving = true
        defer { isSaving = false }
        if let saved = await session.finish(model: model) {
            path.removeLast(path.count)
            path.append(RDTrainingRoute.workoutDetail(saved))
        } else {
            path.removeLast()
        }
    }
}
