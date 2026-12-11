import SwiftUI
import UIKit

/// Recording mode (docs/design/mind/screens/MindSession.dc.html, screen 40) — always dark,
/// no tab bar, guided breathing circle for Calm down, live Watch heart rate, pause/minimize
/// (session keeps running)/end. The idle timer is disabled only while this exact screen is
/// on screen, not for the whole time the session is merely *active* — minimizing to another
/// tab should behave like leaving any other screen.
struct RDMindSessionScreen: View {
    let config: MindSessionConfig
    @Binding var path: NavigationPath
    @ObservedObject private var controller = MindSessionController.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showTooShortAlert = false
    @State private var lastHapticElapsed: TimeInterval = 0
    @ObservedObject private var mirroring = PhoneMindMirroringService.shared

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Text(remainingLabel)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(RDColor.mindSessionMuted)
                .padding(.top, 36)
            circleArea
                .padding(.top, 40)
            instructionText
                .padding(.top, 36)
            statsRow
                .padding(.top, 28)
            Spacer(minLength: 20)
            controlButtons
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RDColor.mindSessionBackground)
        .preferredColorScheme(.dark)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            if !controller.isActive { Task { await controller.start(config: config) } }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .onChange(of: controller.elapsedSeconds) { _, elapsed in
            guard config.type == .calmDown, !controller.isPaused else { return }
            if MindBreathingCalculator.crossedPhaseBoundary(from: lastHapticElapsed, to: elapsed) {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                announceBreathPhase()
            }
            lastHapticElapsed = elapsed
        }
        .onChange(of: controller.discardedTooShortMessage) { _, message in
            if message != nil { showTooShortAlert = true }
        }
        .alert("Not saved", isPresented: $showTooShortAlert) {
            Button("OK") { popOneLevel() }
        } message: {
            Text(controller.discardedTooShortMessage ?? "")
        }
    }

    /// Pops back to whichever screen pushed this one (Home's quick tile, or Setup's Start
    /// button) — used by both "minimize" and "too short, nothing saved."
    private func popOneLevel() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack {
            Button {
                popOneLevel() // Minimize: the session keeps running (MindSessionController is a singleton).
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.10), in: Circle())
                    .foregroundStyle(.white)
            }
            .accessibilityLabel("Minimize, session keeps recording")
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(Color(red: 1, green: 0.42, blue: 0.42)).frame(width: 8, height: 8)
                Text("Recording · \(config.type.title)")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(RDColor.mindSessionMuted)
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
    }

    // MARK: - Time

    private var remainingLabel: String {
        if let remaining = controller.remainingSeconds {
            return "\(timeString(remaining)) left"
        }
        return "\(timeString(controller.elapsedSeconds)) elapsed"
    }

    private func timeString(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Circle

    @ViewBuilder private var circleArea: some View {
        if config.type == .calmDown {
            breathingCircle
        } else {
            plainCircle
        }
    }

    private var breathingState: MindBreathingState {
        MindBreathingCalculator.state(atElapsed: controller.elapsedSeconds)
    }

    private var breathingCircle: some View {
        let state = breathingState
        let scale = reduceMotion ? 1.0 : circleScale(for: state)
        return ZStack {
            Circle().strokeBorder(RDColor.mind.opacity(0.35), lineWidth: 2).frame(width: 280, height: 280)
            Circle().fill(RDColor.mind.opacity(0.35))
                .frame(width: 280, height: 280)
                .scaleEffect(scale)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: scale)
            VStack(spacing: 2) {
                Text(state.phase.instruction)
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(RDColor.mindSessionBackground)
                Text("\(state.secondsRemainingInPhase)")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(RDColor.mindSessionBackground)
            }
        }
        .frame(width: 280, height: 280)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(state.phase.instruction), \(state.secondsRemainingInPhase) seconds")
    }

    /// Grows through inhale, holds at full size through hold, shrinks back through exhale —
    /// matches the mockup's SVG circle "growing/shrinking with the phase" (§4).
    private func circleScale(for state: MindBreathingState) -> Double {
        switch state.phase {
        case .inhale: return 0.72 + 0.28 * state.phaseProgress
        case .hold: return 1.0
        case .exhale: return 1.0 - 0.28 * state.phaseProgress
        }
    }

    private var plainCircle: some View {
        ZStack {
            Circle().strokeBorder(RDColor.mind.opacity(0.35), lineWidth: 2).frame(width: 280, height: 280)
            Circle().fill(RDColor.mind.opacity(0.35)).frame(width: 240, height: 240)
            VStack(spacing: 6) {
                Image(systemName: config.type.systemImage)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(RDColor.mindSessionBackground)
                if config.type == .bodyScan {
                    Text(bodyScanCue)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(RDColor.mindSessionBackground)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 200)
                }
            }
        }
        .frame(width: 280, height: 280)
    }

    /// Body scan's "korte aanwijzingen per lichaamsdeel" (§4) — a fixed head-to-toe sequence,
    /// paced evenly across the chosen duration (or a steady 45s cue when open-ended).
    private var bodyScanCue: String {
        let cues = ["Head and face", "Shoulders and arms", "Chest and back", "Belly and hips", "Legs and feet", "Whole body"]
        let cueLength: TimeInterval = 45
        let index = Int(controller.elapsedSeconds / cueLength) % cues.count
        return cues[index]
    }

    // MARK: - Instruction / stats

    @ViewBuilder private var instructionText: some View {
        if config.type == .calmDown {
            Text("In for 4 · hold for 4 · out for 6.\nLet your shoulders drop.")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(white: 0.9))
                .multilineTextAlignment(.center)
        }
    }

    private var statsRow: some View {
        HStack(spacing: 28) {
            VStack(spacing: 2) {
                Text("Heart rate").font(.system(size: 12, weight: .semibold)).foregroundStyle(RDColor.mindSessionMuted)
                if let bpm = mirroring.heartRateBpm {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(Int(bpm))").font(.system(size: 24, weight: .heavy)).foregroundStyle(.white)
                        Text("bpm").font(.system(size: 13, weight: .semibold)).foregroundStyle(RDColor.mindSessionMuted)
                    }
                } else {
                    Text(controller.isRecordingOnWatch ? "—" : "No Watch").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
            }
            if config.type == .calmDown {
                VStack(spacing: 2) {
                    Text("Breaths").font(.system(size: 12, weight: .semibold)).foregroundStyle(RDColor.mindSessionMuted)
                    Text("\(breathingState.completedBreaths)").font(.system(size: 24, weight: .heavy)).foregroundStyle(.white)
                    Text("guided, not measured").font(.system(size: 11, weight: .regular)).foregroundStyle(RDColor.mindSessionMuted)
                }
            }
        }
    }

    // MARK: - Controls

    private var controlButtons: some View {
        HStack(spacing: 12) {
            Button {
                controller.isPaused ? controller.resume() : controller.pause()
            } label: {
                Text(controller.isPaused ? "Resume" : "Pause")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(Color.white.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            Button {
                Task {
                    await controller.end()
                    if let session = controller.lastFinishedSession { path.append(RDMindRoute.summary(session)) }
                }
            } label: {
                Text("End")
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(RDColor.mindSessionBackground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .background(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
    }

    private func announceBreathPhase() {
        let state = breathingState
        UIAccessibility.post(notification: .announcement, argument: state.phase.instruction)
    }
}
