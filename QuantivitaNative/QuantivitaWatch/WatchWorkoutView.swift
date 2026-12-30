import CoreText
import HealthKit
import SwiftUI
import UIKit

/// Home (Body Battery) → Start → Active (workout running) → Pause-End → Summary, all driven by
/// WatchWorkoutManager. `screen` is simple explicit-navigation state (buttons set it directly)
/// rather than a NavigationStack — matches the mockups, which are plain full-screen swaps with no
/// back-stack concept beyond a single "back" chevron on a couple of screens.
private enum WatchScreen: Equatable {
    case home, start, active, controls, summary
}

struct WatchWorkoutView: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @State private var screen: WatchScreen = .home

    var body: some View {
        Group {
            switch screen {
            case .home: WatchHomeScreen(screen: $screen)
            case .start: WatchStartScreen(screen: $screen)
            case .active: WatchActiveScreen(screen: $screen)
            case .controls: WatchControlsScreen(screen: $screen)
            case .summary: WatchSummaryScreen(screen: $screen)
            }
        }
        .onAppear { manager.recoverIfNeeded() }
        // Covers both paths into a running workout: tapping Strength/Run, and a recovered one.
        .onChange(of: manager.isActive) { _, isActive in
            if isActive, screen == .home || screen == .start { screen = .active }
        }
        .onChange(of: manager.justFinished) { _, justFinished in
            if justFinished { screen = .summary }
        }
    }
}

/// Shared across every screen below — RDTheme's Color(hex:) lives in the iOS-only UI target,
/// so this is its own small copy rather than pulling a design-system file into the watch
/// target for one initializer.
/// Quantivita huisstijl on the Watch: always the dark theme (docs/design/dec11/screens/Watch*).
extension Color {
    static let watchInk = Color(hex: "F4F6F8")
    /// Text and icons on a mint fill.
    static let watchOnMint = Color(hex: "0B0F14")
    static let watchDanger = Color(hex: "FF9C9C")
}

/// Space Grotesk (asset "SpaceGrotesk", SIL OFL 1.1) for large numbers, semibold. Registered
/// from a file: SwiftUI looks fonts up again by URL, and a font loaded from memory crashes there.
enum WatchFont {
    private static let isRegistered: Bool = {
        guard let data = NSDataAsset(name: "SpaceGrotesk")?.data,
              let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return false }
        let url = caches.appendingPathComponent("SpaceGrotesk-\(data.count).ttf")
        if !FileManager.default.fileExists(atPath: url.path) {
            guard (try? data.write(to: url, options: .atomic)) != nil else { return false }
        }
        // A second registration fails harmlessly; display(_:) checks the family resolves.
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return true
    }()

    static func display(_ size: CGFloat) -> Font {
        let fallback = Font.system(size: size, weight: .semibold).monospacedDigit()
        guard isRegistered else { return fallback }
        let wghtAxis = NSNumber(value: 0x7767_6874) // 'wght'
        let attributes = [
            kCTFontFamilyNameAttribute: "Space Grotesk",
            kCTFontVariationAttribute: [wghtAxis: 600],
        ] as [CFString: Any] as CFDictionary
        let font = CTFontCreateWithFontDescriptor(CTFontDescriptorCreateWithAttributes(attributes), size, nil)
        guard (CTFontCopyFamilyName(font) as String) == "Space Grotesk" else { return fallback }
        return Font(font).monospacedDigit()
    }
}

extension Color {
    init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&value)
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

private func watchTimeText(_ seconds: TimeInterval) -> String {
    let total = Int(seconds)
    return String(format: "%02d:%02d", total / 60, total % 60)
}

// MARK: - 28. Home

private struct WatchHomeScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen
    @State private var showMindfulness = false

    // nil (snapshot not synced from the iPhone yet) must read as "no data", never as a
    // literal 0% (dec11 handoff problem 4) — the ring still draws empty, but the number
    // reads "--" instead of claiming an actual zero reading.
    private var percent: Int? { manager.snapshot.bodyBatteryPercent }

    var body: some View {
        VStack(spacing: 6) {
            Text("Quantivita")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(hex: "4FE3C1"))
                .frame(maxWidth: .infinity, alignment: .leading)
            ZStack {
                Circle().stroke(Color(hex: "142D2C"), lineWidth: 10)
                Circle()
                    .trim(from: 0, to: CGFloat(percent ?? 0) / 100)
                    .stroke(Color(hex: "4FE3C1"), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 2) {
                    if let percent {
                        HStack(alignment: .firstTextBaseline, spacing: 0) {
                            Text("\(percent)").font(WatchFont.display(30))
                            Text("%").font(.system(size: 15, weight: .semibold))
                        }
                    } else {
                        Text("--").font(WatchFont.display(30))
                    }
                    Text("BODY BATTERY").font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: "A9B3C1"))
                }
            }
            .frame(width: 104, height: 104)
            HStack(spacing: 14) {
                // "No data yet" must never read as a literal 0% (dec11 handoff problem 4) —
                // matches sleepLabel's own "--" fallback right next to it, which this file
                // already got right.
                statPair(value: manager.snapshot.recoveryPercent.map { "\($0)%" } ?? "--", label: "recovery")
                statPair(value: manager.snapshot.sleepLabel ?? "--", label: "sleep")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color(hex: "A9B3C1"))
            Button { screen = manager.isActive ? .active : .start } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill").font(.system(size: 13, weight: .semibold))
                    Text(manager.isActive ? "Resume workout" : "Start workout").font(.system(size: 15, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "1A222D"), in: RoundedRectangle(cornerRadius: 22))
            .foregroundStyle(Color.watchInk)
            Button { showMindfulness = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "figure.mind.and.body").font(.system(size: 11))
                    Text("Mindfulness").font(.system(size: 14, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 38)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "142D2C"), in: RoundedRectangle(cornerRadius: 19))
            .foregroundStyle(Color(hex: "4FE3C1"))
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "0B0F14"))
        .fullScreenCover(isPresented: $showMindfulness) {
            WatchMindView(isPresented: $showMindfulness)
                .environmentObject(QuantivitaWatchDelegate.mindManager)
        }
    }

    private func statPair(value: String, label: String) -> some View {
        (Text(value).foregroundStyle(Color.watchInk).fontWeight(.semibold) + Text(" " + label))
    }
}

// MARK: - 29. Start

private struct WatchStartScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen

    var body: some View {
        VStack(spacing: 6) {
            Button { screen = .home } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
                    Text("Start").font(.system(size: 14, weight: .semibold))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color(hex: "4FE3C1"))
            .frame(maxWidth: .infinity, alignment: .leading)

            // Both are recorded by the watch itself. Exercises and sets are logged in Progressa.
            startOption(title: "Strength", subtitle: "Time and heart rate", tint: Color(hex: "4FE3C1"), systemImage: "dumbbell.fill") {
                manager.start(activityType: .traditionalStrengthTraining)
            }
            startOption(title: "Run", subtitle: "Outdoor", tint: Color(hex: "4FE3C1"), systemImage: "figure.run") {
                manager.start(activityType: .running, locationType: .outdoor)
            }
            if let error = manager.lastError {
                Text(error).font(.system(size: 10)).foregroundStyle(Color.watchDanger).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "0B0F14"))
    }

    private func startOption(title: String, subtitle: String, tint: Color, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 15, weight: .semibold))
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Color(hex: "A9B3C1"))
                }
                Spacer()
                Image(systemName: systemImage).foregroundStyle(tint)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .foregroundStyle(Color.watchInk)
        }
        .buttonStyle(.plain)
        .background(Color(hex: "121821"), in: RoundedRectangle(cornerRadius: 18))
    }

}

// MARK: - 30. Workout running

private struct WatchActiveScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(manager.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color(hex: "4FE3C1"))
                Spacer()
                Text("● REC").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: "A9B3C1"))
            }
            Text(watchTimeText(manager.elapsedSeconds))
                .font(.system(size: 36, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Color(hex: "FFB27A"))
            HStack(spacing: 14) {
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill").foregroundStyle(Color(hex: "FF9C9C")).font(.system(size: 12))
                    Text(manager.heartRateBpm.map { "\(Int($0))" } ?? "--")
                    Text("BPM").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: "A9B3C1"))
                }
                HStack(spacing: 2) {
                    Text("\(Int(manager.activeEnergyKcal))")
                    Text("KCAL").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(hex: "A9B3C1"))
                }
            }
            .font(WatchFont.display(18))
            .foregroundStyle(Color.watchInk)
            if let error = manager.lastError {
                Text(error).font(.system(size: 10)).foregroundStyle(Color.watchDanger).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            // Stands in for the mockup's page-indicator dots (left → Pause/End, right →
            // watchOS's own Now Playing glance) — a true horizontal TabView page needs a
            // real device to confirm it doesn't fight the system's own paging, so this is a
            // plain tap instead for now; see the Deel C report.
            Button { screen = .controls } label: {
                HStack(spacing: 4) {
                    dot(filled: false)
                    dot(filled: true)
                    dot(filled: false)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "0B0F14"))
    }

    private func dot(filled: Bool) -> some View {
        Circle().fill(filled ? Color.watchInk : Color(hex: "1A222D")).frame(width: 5, height: 5)
    }
}

// MARK: - 32. Pause/End

private struct WatchControlsScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen
    @State private var ending = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(watchTimeText(manager.elapsedSeconds))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Color(hex: "FFB27A"))
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                controlButton(title: "End", background: Color(hex: "2D2327"), icon: "xmark", iconColor: Color(hex: "FF9C9C")) {
                    guard !ending else { return }
                    ending = true
                    Task {
                        await manager.finish(metadata: manager.defaultMetadata())
                        ending = false
                    }
                }
                controlButton(
                    title: manager.runningState == .paused ? "Resume" : "Pause",
                    background: Color(hex: "2D2622"),
                    icon: manager.runningState == .paused ? "play.fill" : "pause.fill",
                    iconColor: Color(hex: "FFB27A")
                ) {
                    manager.runningState == .paused ? manager.resume() : manager.pause()
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "0B0F14"))
    }

    private func controlButton(title: String, background: Color, icon: String, iconColor: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(background).frame(width: 64, height: 64)
                    Image(systemName: icon).foregroundStyle(iconColor).font(WatchFont.display(20))
                }
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.watchInk)
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 33. Summary

private struct WatchSummaryScreen: View {
    @EnvironmentObject private var manager: WatchWorkoutManager
    @Binding var screen: WatchScreen

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                Text("Workout saved").font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(Color(hex: "5EE08A"))
            Text(manager.title)
                .font(WatchFont.display(18)).foregroundStyle(Color.watchInk)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                statTile("TIME", watchTimeText(manager.elapsedSeconds), color: Color(hex: "FFB27A"))
                // Most recent live reading, not a true session average — the HealthKit
                // builder's own average needs the still-live statistics snapshot this
                // manager doesn't keep past finish(); same approximation the previous
                // single-screen summary already used.
                statTile("AVG HR", manager.heartRateBpm.map { "\(Int($0))" } ?? "--", color: Color.watchInk)
                statTile("KCAL", "\(Int(manager.activeEnergyKcal))", color: Color.watchInk)
            }
            Text("Saved to Apple Health and Quantivita. Details on your iPhone.")
                .font(.system(size: 11)).foregroundStyle(Color(hex: "A9B3C1"))
            Spacer(minLength: 0)
            Button {
                manager.dismissSummary()
                screen = .home
            } label: {
                Text("Done").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 40)
            }
            .buttonStyle(.plain)
            .background(Color(hex: "121821"), in: RoundedRectangle(cornerRadius: 20))
            .foregroundStyle(Color.watchInk)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: "0B0F14"))
    }

    private func statTile(_ label: String, _ value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color(hex: "A9B3C1"))
            Text(value).font(WatchFont.display(18)).foregroundStyle(color).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview {
    WatchWorkoutView().environmentObject(WatchWorkoutManager())
}
