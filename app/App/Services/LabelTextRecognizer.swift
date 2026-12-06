import BakerNutrition
import ImageIO
import UIKit
import Vision

/// Reads a nutrition label photo on the device with Vision text recognition and returns its
/// table rows (`OCRRows`) for `NutritionLabelParser`. The photo is never written to disk, never
/// leaves the phone and is not stored with the food.
enum LabelTextRecognizer {
    enum Failure: Error { case unreadableImage }

    /// Reads a still from the label cover. The image stays in memory and is dropped after.
    static func lines(from image: UIImage) async throws -> [String] {
        try await observations(from: image).lines
    }

    struct Reading: Sendable {
        var lines: [String]
        var boxes: [NutrientKey: CGRect]
    }

    static func observations(from image: UIImage) async throws -> Reading {
        guard let cgImage = image.cgImage else { throw Failure.unreadableImage }
        let orientation = CGImagePropertyOrientation(image.imageOrientation)
        return try await Task.detached(priority: .userInitiated) {
            try recognize(cgImage, orientation: orientation)
        }.value
    }

    /// `VNRecognizeTextRequest` at the accurate level runs on every supported iOS version; the
    /// iOS 26 document request would need a second path for iOS 17–25.
    static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation) throws -> Reading {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["en-US", "en-GB"]
        try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
        let fragments = (request.results ?? []).compactMap { observation -> OCRFragment? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let box = observation.boundingBox
            return OCRFragment(text: text, minX: box.minX, minY: box.minY, width: box.width, height: box.height)
        }
        var boxes: [NutrientKey: CGRect] = [:]
        for row in OCRRows.grouped(fragments) {
            let line = row.map(\.text).joined(separator: "  ")
            guard let key = NutritionLabelParser.highlightKey(line), boxes[key] == nil else { continue }
            boxes[key] = row.reduce(CGRect.null) { box, fragment in
                box.union(CGRect(x: fragment.minX, y: 1 - fragment.minY - fragment.height,
                                 width: fragment.width, height: fragment.height))
            }
        }
        return Reading(lines: OCRRows.lines(from: fragments), boxes: boxes)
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
