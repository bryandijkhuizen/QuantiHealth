import AVFoundation
import SwiftUI
import UIKit
import VisionKit

/// Scan label: photograph the nutrition table and the values per 100 are filled in.
struct ScanLabelScreen: View {
    let onValues: (LabelValues) -> Void

    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var camera = LabelCamera()
    @State private var isReading = false
    @State private var couldNotRead = false
    @Environment(\.openURL) private var openURL

    private var cameraWorks: Bool { DataScannerViewController.isSupported && access == .authorized }

    var body: some View {
        VPDetailScreen(title: String(localized: "Scan label")) {
            preview
                .frame(maxWidth: .infinity)
                .frame(height: 420)
                .background(VPColor.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: VPRadius.sheet, style: .continuous))
            if cameraWorks {
                VStack(spacing: VPSpacing.xxs) {
                    Text(isReading ? String(localized: "Reading the label") : String(localized: "Hold the nutrition table inside the frame"))
                        .vpText(.bodyStrong)
                    Text(isReading ? String(localized: "One moment.") : String(localized: "Flat, sharp and with enough light. You check the numbers afterwards."))
                        .vpText(.small, color: VPColor.inkMuted)
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, VPSpacing.xs)
                .accessibilityElement(children: .combine)
            }
            if couldNotRead {
                VPNotice(
                    title: String(localized: "No values found."),
                    message: String(localized: "Move closer so the table fills the frame, or type the values yourself.")
                )
            }
        } bar: {
            Button(String(localized: "Read label"), action: read)
                .buttonStyle(.vpPrimary)
                .disabled(!cameraWorks || isReading)
        }
        .task {
            if access == .notDetermined, DataScannerViewController.isSupported {
                access = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
            }
        }
    }

    @ViewBuilder
    private var preview: some View {
        if cameraWorks {
            LabelCameraView(camera: camera)
                .overlay {
                    RoundedRectangle(cornerRadius: VPRadius.card, style: .continuous)
                        .strokeBorder(VPColor.honey, lineWidth: 3)
                        .padding(VPSpacing.xl)
                        .accessibilityHidden(true)
                }
                .overlay { if isReading { ProgressView().controlSize(.large).tint(VPColor.honey) } }
        } else if !DataScannerViewController.isSupported {
            state(
                String(localized: "The camera cannot read labels here"),
                String(localized: "Type the values from the label instead.")
            )
        } else if access == .notDetermined {
            ProgressView().tint(VPColor.inkMuted)
        } else {
            VStack(spacing: VPSpacing.m) {
                state(
                    String(localized: "Vitaplate cannot use the camera"),
                    String(localized: "Allow the camera in Settings to read a label, or type the values.")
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
            Image(systemName: "text.viewfinder")
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(VPColor.inkMuted)
                .accessibilityHidden(true)
            Text(title).vpText(.bodyStrong)
            Text(message).vpText(.small, color: VPColor.inkMuted)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, VPSpacing.xl)
    }

    private func read() {
        isReading = true
        couldNotRead = false
        Task {
            var values = LabelValues()
            if let photo = await camera.photo() { values = await LabelReader.read(photo) }
            isReading = false
            if values.isUsable {
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onValues(values)
            } else {
                couldNotRead = true
            }
        }
    }
}

/// Keeps hold of the camera so the screen can ask it for a photo.
@MainActor
final class LabelCamera {
    fileprivate weak var scanner: DataScannerViewController?

    func photo() async -> UIImage? { try? await scanner?.capturePhoto() }
}

/// The live camera picture. The text is read from a photo, not while it moves.
private struct LabelCameraView: UIViewControllerRepresentable {
    let camera: LabelCamera

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(
            recognizedDataTypes: [.text()],
            qualityLevel: .accurate,
            recognizesMultipleItems: false,
            isHighFrameRateTrackingEnabled: false,
            isHighlightingEnabled: false
        )
        camera.scanner = scanner
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: ()) {
        scanner.stopScanning()
    }
}
