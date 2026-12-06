import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Downscales and re-encodes a captured meal photo per `ImageProcessingPolicy`
/// (BakerCore): longest side ≤ 1024, JPEG, alpha stripped. The size math and
/// policy live in the dependency-free core (unit tested); this adapter only does
/// the actual CoreGraphics render + JPEG encode. The perception client accepts JPEG
/// only and we always send JPEG.
enum MealPhotoPreprocessor {
    struct Processed: Equatable {
        var data: Data
        var contentType: String
    }

    enum PreprocessError: LocalizedError {
        case unreadableImage
        case encodingFailed

        var errorDescription: String? {
            switch self {
            case .unreadableImage:
                return "The captured image could not be read."
            case .encodingFailed:
                return "The captured image could not be encoded for upload."
            }
        }
    }

    /// Process raw image bytes (e.g. from the camera/picker) into an
    /// upload-ready JPEG. Falls back to a lower quality if the primary encode
    /// exceeds `maxImageSizeBytes`.
    static func process(imageData: Data) throws -> Processed {
        #if canImport(UIKit)
        guard let image = UIImage(data: imageData) else {
            throw PreprocessError.unreadableImage
        }
        return try process(image: image)
        #else
        // No image pipeline off-device; upstream callers only invoke this on iOS.
        throw PreprocessError.unreadableImage
        #endif
    }

    #if canImport(UIKit)
    static func process(image: UIImage) throws -> Processed {
        let sourcePixels = ImageProcessingPolicy.PixelSize(
            width: Int((image.size.width * image.scale).rounded()),
            height: Int((image.size.height * image.scale).rounded())
        )
        let target = ImageProcessingPolicy.targetSize(for: sourcePixels)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        // Opaque render strips any alpha channel (contract: no alpha).
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(
            size: CGSize(width: target.width, height: target.height),
            format: format
        )
        let rendered = renderer.image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: target.width, height: target.height))
        }

        guard var jpeg = rendered.jpegData(compressionQuality: ImageProcessingPolicy.jpegQuality) else {
            throw PreprocessError.encodingFailed
        }
        if jpeg.count > BakerNutritionConstants.maxImageSizeBytes,
           let smaller = rendered.jpegData(compressionQuality: BakerNutritionConstants.jpegQualityFallback) {
            jpeg = smaller
        }
        return Processed(data: jpeg, contentType: ImageProcessingPolicy.outputContentType)
    }
    #endif
}
