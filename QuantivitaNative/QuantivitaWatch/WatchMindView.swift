import SwiftUI

/// Watch-side Mindfulness screens (docs/design/mind/PROMPT.md §6) — a self-contained flow
/// (Home's "Mindfulness" entry → quick-start → breathing/timer → End) driven by
/// WatchMindManager, parallel to WatchWorkoutView's workout flow. A session started here
/// runs fully locally (no round-trip through the iPhone needed to begin) and still mirrors
/// back to PhoneMindMirroringService via `startMirroringToCompanionDevice()`, the same
/// "sync with the iPhone" mechanism workouts already use — see WatchMindManager.start().
enum WatchMindScreen: Equatable {
    case home, active, summary
}

struct WatchMindView: View {
    @EnvironmentObject private var manager: WatchMindManager
    @Binding var isPresented: Bool
    @State private var screen: WatchMindScreen = .home

    var body: some View {
        Group {
            switch screen {
            case .home: WatchMindHomeScreen(isPresented: $isPresented)
            case .active: WatchMindActiveScreen(screen: $screen)
            case .summary: WatchMindSummaryScreen(screen: $screen, isPresented: $isPresented)
            }
        }
        .onChange(of: manager.isActive) { _, isActive in
            if isActive, screen == .home { screen = .active }
        }
        .onChange(of: manager.justFinished) { _, justFinished in
            if justFinished { screen = .summary }
        }
    }
}

private extension Color {
    init(mindHex: String) {
        var value: UInt64 = 0
        Scanner(string: mindHex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

private func mindTimeText(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    return String(format: "%02d:%02d", total / 60, total % 60)
}

private struct WatchMindHomeScreen: View {
    @Binding var isPresented: Bool
    @EnvironmentObject private var manager: WatchMindManager

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack {
                    Button { isPresented = false } label: {
                        Image(systemName: "chevron.left").font(.system(size: 14, weight: .bold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color(mindHex: "9FD9D1"))
                    Text("Mindfulness").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    Spacer()
                }
                ForEach(MindSessionType.allCases) { type in
                    Button {
                        manager.start(type: type, externalId: UUID().uuidString)
                    } label: {
                        HStack {
                            Image(systemName: type.systemImage)
                            Text(type.title).font(.system(size: 14, weight: .semibold))
                            Spacer()
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .padding(.horizontal, 10)
                    }
                    .buttonStyle(.plain)
                    .background(Color(mindHex: "1C2E2B"), in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(.white)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .background(Color.black)
    }
}

private struct WatchMindActiveScreen: View {
    @Binding var screen: WatchMindScreen
    @EnvironmentObject private var manager: WatchMindManager

    private var breathingState: MindBreathingState {
        MindBreathingCalculator.state(atElapsed: manager.elapsedSeconds)
    }

    var body: some View {
        VStack(spacing: 8) {
            Text("Recording · \(manager.activeType.title)")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color(mindHex: "9FD9D1"))
            ZStack {
                Circle().fill(Color(mindHex: "2E7D74").opacity(0.4))
                    .frame(width: circleSize, height: circleSize)
                VStack(spacing: 2) {
                    if manager.activeType == .calmDown {
                        Text(breathingState.phase.instruction).font(.system(size: 15, weight: .bold))
                        Text("\(breathingState.secondsRemainingInPhase)").font(.system(size: 12, weight: .semibold))
                    } else {
                        Text(mindTimeText(manager.elapsedSeconds)).font(.system(size: 18, weight: .bold))
                    }
                }
                .foregroundStyle(Color(mindHex: "0E2826"))
            }
            if let bpm = manager.heartRateBpm {
                Text("\(Int(bpm)) bpm").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            }
            HStack(spacing: 8) {
                Button {
                    manager.runningState == .paused ? manager.resume() : manager.pause()
                } label: {
                    Image(systemName: manager.runningState == .paused ? "play.fill" : "pause.fill")
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(.white)
                Button {
                    Task { await manager.finish() }
                } label: {
                    Text("End").font(.system(size: 14, weight: .bold)).frame(width: 60, height: 36)
                }
                .buttonStyle(.plain)
                .background(.white, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(Color(mindHex: "0E2826"))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(mindHex: "0E2826"))
    }

    private var circleSize: CGFloat { manager.activeType == .calmDown ? 110 : 90 }
}

private struct WatchMindSummaryScreen: View {
    @Binding var screen: WatchMindScreen
    @Binding var isPresented: Bool
    @EnvironmentObject private var manager: WatchMindManager

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 30)).foregroundStyle(Color(mindHex: "4FB3A7"))
            Text("Saved").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
            Text("\(manager.activeType.title) · \(mindTimeText(manager.elapsedSeconds))")
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(mindHex: "9FD9D1"))
            Button("Done") {
                manager.dismissSummary()
                isPresented = false
            }
            .buttonStyle(.plain)
            .frame(width: 100, height: 36)
            .background(.white, in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(Color(mindHex: "0E2826"))
            .font(.system(size: 14, weight: .bold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(mindHex: "0E2826"))
    }
}
