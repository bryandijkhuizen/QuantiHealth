import CoreText
import SwiftUI
import UIKit

/// The watch app's root: Home, or a workout an older version was still recording.
struct WatchRootView: View {
    @EnvironmentObject private var leftover: WatchLeftoverWorkout

    var body: some View {
        Group {
            if leftover.session != nil { WatchLeftoverWorkoutView() } else { WatchHomeScreen() }
        }
        .onAppear { leftover.recoverIfNeeded() }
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

// MARK: - 28. Home

private struct WatchHomeScreen: View {
    @EnvironmentObject private var model: WatchHomeModel
    @EnvironmentObject private var mind: WatchMindManager
    @State private var showMindfulness = false

    // nil (snapshot not synced from the iPhone yet) must read as "no data", never as a
    // literal 0% (dec11 handoff problem 4) — the ring still draws empty, but the number
    // reads "--" instead of claiming an actual zero reading.
    private var percent: Int? { model.snapshot.bodyBatteryPercent }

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
                statPair(value: model.snapshot.recoveryPercent.map { "\($0)%" } ?? "--", label: "recovery")
                statPair(value: model.snapshot.sleepLabel ?? "--", label: "sleep")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color(hex: "A9B3C1"))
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
        }
        // A session picked up after a restart opens by itself.
        .onChange(of: mind.wasRecovered) { _, wasRecovered in
            if wasRecovered { showMindfulness = true }
        }
    }

    private func statPair(value: String, label: String) -> some View {
        (Text(value).foregroundStyle(Color.watchInk).fontWeight(.semibold) + Text(" " + label))
    }
}

#Preview {
    WatchHomeScreen().environmentObject(WatchHomeModel()).environmentObject(WatchMindManager())
}
