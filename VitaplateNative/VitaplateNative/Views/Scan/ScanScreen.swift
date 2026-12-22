import AVFoundation
import SwiftUI
import UIKit

/// Scan: point the camera at a barcode and it is looked up. Or type the number.
struct ScanScreen: View {
    /// Looks the code up and moves on to the next screen.
    let lookUp: (String) async -> Void

    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var isLooking = false
    @State private var lightIsOn = false
    @State private var asksNumber = false
    @State private var typed = ""
    @State private var numberProblem = false
    @Environment(\.openURL) private var openURL

    private var cameraWorks: Bool { BarcodeScannerView.isSupported && access == .authorized }

    var body: some View {
        VPDetailScreen(title: String(localized: "Scan barcode")) {
            camera
                .frame(maxWidth: .infinity)
                .frame(height: 420)
                .background(VPColor.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: VPRadius.sheet, style: .continuous))
            // Without a working camera the box above already says what to do.
            if cameraWorks || isLooking {
            VStack(spacing: VPSpacing.xxs) {
                Text(isLooking ? String(localized: "Looking it up") : String(localized: "Hold the barcode inside the frame"))
                    .vpText(.bodyStrong)
                Text(isLooking ? String(localized: "One moment.") : String(localized: "It scans by itself."))
                    .vpText(.small, color: VPColor.inkMuted)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.vertical, VPSpacing.xs)
            .accessibilityElement(children: .combine)
            }
            if numberProblem {
                VPNotice(
                    title: String(localized: "That is not a full barcode."),
                    message: String(localized: "A barcode has 8, 12 or 13 digits. Check the last digit too.")
                )
            }
            HStack(spacing: VPSpacing.xs) {
                Button(lightIsOn ? String(localized: "Light off") : String(localized: "Light on")) { setLight(!lightIsOn) }
                    .buttonStyle(.vpSecondary)
                    .disabled(!cameraWorks || !Self.hasLight)
                Button(String(localized: "Type the number")) {
                    typed = ""
                    asksNumber = true
                }
                .buttonStyle(.vpSecondary)
            }
        } bar: {
            EmptyView()
        }
        .alert(String(localized: "Type the number"), isPresented: $asksNumber) {
            TextField(String(localized: "Barcode"), text: $typed).keyboardType(.numberPad)
            Button(String(localized: "Look up")) { submitTyped() }
            Button(String(localized: "Cancel"), role: .cancel) {}
        } message: {
            Text(String(localized: "The digits under the barcode."))
        }
        .task {
            if access == .notDetermined, BarcodeScannerView.isSupported {
                access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
            }
        }
        .onDisappear { setLight(false) }
    }

    @ViewBuilder
    private var camera: some View {
        if cameraWorks {
            BarcodeScannerView(isActive: !isLooking) { code in find(code, scanned: true) }
                .overlay {
                    RoundedRectangle(cornerRadius: VPRadius.card, style: .continuous)
                        .strokeBorder(VPColor.honey, lineWidth: 3)
                        .frame(width: 270, height: 160)
                        .accessibilityHidden(true)
                }
                .overlay { if isLooking { ProgressView().controlSize(.large).tint(VPColor.honey) } }
        } else if !BarcodeScannerView.isSupported {
            state(
                String(localized: "The camera cannot scan here"),
                String(localized: "Type the number under the barcode instead.")
            )
        } else if access == .notDetermined {
            ProgressView().tint(VPColor.inkMuted)
        } else {
            VStack(spacing: VPSpacing.m) {
                state(
                    String(localized: "Vitaplate cannot use the camera"),
                    String(localized: "Allow the camera in Settings to scan, or type the number.")
                )
                Button(String(localized: "Open Settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(.vpSecondaryCompact)
            }
        }
    }

    private func state(_ title: String, _ message: String) -> some View {
        VStack(spacing: VPSpacing.xs) {
            Image(systemName: "barcode.viewfinder")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(VPColor.inkMuted)
                .accessibilityHidden(true)
            Text(title).vpText(.bodyStrong)
            Text(message).vpText(.small, color: VPColor.inkMuted)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, VPSpacing.xl)
    }

    private func submitTyped() {
        guard let code = Barcode.normalised(typed), Barcode.hasValidCheckDigit(code) else {
            numberProblem = true
            return
        }
        find(code, scanned: false)
    }

    private func find(_ code: String, scanned: Bool) {
        guard !isLooking else { return }
        numberProblem = false
        isLooking = true
        if scanned { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        Task {
            await lookUp(code)
            isLooking = false
        }
    }

    private static var hasLight: Bool { AVCaptureDevice.default(for: .video)?.hasTorch ?? false }

    private func setLight(_ on: Bool) {
        guard on != lightIsOn, let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
        do {
            try device.lockForConfiguration()
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
            lightIsOn = on
        } catch {
            lightIsOn = false
        }
    }
}
