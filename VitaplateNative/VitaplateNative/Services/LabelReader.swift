import UIKit
import Vision

/// Reads the text of a photographed nutrition label on the device and hands it to `LabelRule`.
enum LabelReader {
    static func read(_ image: UIImage) async -> LabelValues {
        guard let picture = image.cgImage else { return LabelValues() }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            // Correcting to words would damage the numbers.
            request.usesLanguageCorrection = false
            try? VNImageRequestHandler(cgImage: picture, orientation: orientation).perform([request])
            let pieces = (request.results ?? []).compactMap { found -> LabelPiece? in
                guard let text = found.topCandidates(1).first?.string else { return nil }
                let box = found.boundingBox
                return LabelPiece(text: text, x: box.minX, y: 1 - box.midY, height: box.height)
            }
            return LabelRule.values(from: LabelRule.lines(pieces))
        }.value
    }
}

private extension CGImagePropertyOrientation {
    init(_ orientation: UIImage.Orientation) {
        switch orientation {
        case .up: self = .up
        case .down: self = .down
        case .left: self = .left
        case .right: self = .right
        case .upMirrored: self = .upMirrored
        case .downMirrored: self = .downMirrored
        case .leftMirrored: self = .leftMirrored
        case .rightMirrored: self = .rightMirrored
        @unknown default: self = .up
        }
    }
}
