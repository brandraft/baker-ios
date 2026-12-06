import Foundation

/// Pure image-preprocessing policy (no UIKit/CoreGraphics). The app-target
/// adapter reads a captured image's pixel dimensions, asks this policy for the
/// target size + encoding parameters, then performs the actual downscale/encode.
/// Keeping the size math here makes the "longest side ≤ 1024, JPEG, strip alpha"
/// contract unit-testable without a rendering context.
public enum ImageProcessingPolicy {
    /// Longest-side cap for uploaded scan photos (contract: 1024).
    public static let maxDimension = BakerNutritionConstants.maxImageDimension
    /// Primary JPEG quality; the adapter may fall back to
    /// `BakerNutritionConstants.jpegQualityFallback` if the encoded bytes
    /// exceed `BakerNutritionConstants.maxImageSizeBytes`.
    public static let jpegQuality = 0.8
    /// The perception client receives JPEG with alpha stripped.
    public static let outputContentType = "image/jpeg"
    public static let stripsAlpha = true

    public struct PixelSize: Equatable, Sendable {
        public var width: Int
        public var height: Int

        public init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }

        public var longestSide: Int { max(width, height) }
    }

    /// Compute the target pixel size after downscaling so the longest side is at
    /// most `maxDimension`. Aspect ratio is preserved; images already within the
    /// cap are returned unchanged. Degenerate (non-positive) inputs are clamped
    /// to at least 1×1 so the adapter never divides by zero.
    public static func targetSize(
        for source: PixelSize,
        maxDimension: Int = maxDimension
    ) -> PixelSize {
        let width = max(source.width, 0)
        let height = max(source.height, 0)
        guard width > 0, height > 0 else {
            return PixelSize(width: max(width, 1), height: max(height, 1))
        }

        let longest = max(width, height)
        guard longest > maxDimension else {
            return PixelSize(width: width, height: height)
        }

        let scale = Double(maxDimension) / Double(longest)
        let scaledWidth = max(Int((Double(width) * scale).rounded()), 1)
        let scaledHeight = max(Int((Double(height) * scale).rounded()), 1)
        return PixelSize(width: scaledWidth, height: scaledHeight)
    }

    /// Whether an image of `source` size needs to be downscaled at all.
    public static func requiresDownscale(_ source: PixelSize, maxDimension: Int = maxDimension) -> Bool {
        source.longestSide > maxDimension
    }
}
