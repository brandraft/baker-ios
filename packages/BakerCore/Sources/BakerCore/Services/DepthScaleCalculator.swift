import Foundation
import BakerNutrition

/// Pure camera-depth → physical scene scale math (UIKit/AVFoundation-free for cross-platform tests).
public enum DepthScaleCalculator {
    public static let minimumSamples = 16
    public static let minDepthMeters: Double = 0.10
    public static let maxDepthMeters: Double = 2.00

    /// Computes upright physical frame width/height (cm) at the center of the meal from
    /// center-region absolute depth samples (in meters) and camera intrinsic parameters.
    /// Pass `isRotated90: true` when EXIF orientation is 5…8 (e.g. standard portrait iPhone photos).
    public static func sceneScale(
        centerDepthsMeters: [Double],
        focalLengthX: Double,
        focalLengthY: Double,
        referenceWidth: Double,
        referenceHeight: Double,
        isRotated90: Bool = false
    ) -> SceneScale? {
        guard focalLengthX.isFinite, focalLengthX > 0,
              focalLengthY.isFinite, focalLengthY > 0,
              referenceWidth.isFinite, referenceWidth > 0,
              referenceHeight.isFinite, referenceHeight > 0 else {
            return nil
        }

        let valid = centerDepthsMeters
            .filter { $0.isFinite && $0 >= minDepthMeters && $0 <= maxDepthMeters }
            .sorted()
        guard valid.count >= minimumSamples else { return nil }

        let distanceM = median(valid)
        let fx = isRotated90 ? focalLengthY : focalLengthX
        let fy = isRotated90 ? focalLengthX : focalLengthY
        let widthPx = isRotated90 ? referenceHeight : referenceWidth
        let heightPx = isRotated90 ? referenceWidth : referenceHeight

        let distanceCm = round1(distanceM * 100)
        let frameWidthCm = round1(distanceM * 100 * (widthPx / fx))
        let frameHeightCm = round1(distanceM * 100 * (heightPx / fy))

        let scale = SceneScale(
            distanceCm: distanceCm,
            frameWidthCm: frameWidthCm,
            frameHeightCm: frameHeightCm
        )
        return scale.isValid ? scale : nil
    }

    private static func median(_ sorted: [Double]) -> Double {
        let mid = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}
