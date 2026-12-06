import Foundation
import XCTest
import BakerNutrition
@testable import BakerCore

final class DepthScaleCalculatorTests: XCTestCase {
    func testComputesPhysicalFrameSpanForLandscapeAndPortraitPhotos() throws {
        // 30 cm away, typical iPhone wide lens (~3000 px focal length on 4032x3024 sensor).
        // Sensor width span = 30 * (4032 / 3000) = 40.3 cm; height span = 30 * (3024 / 3000) = 30.2 cm.
        let samples = Array(repeating: 0.30, count: 20)

        let landscape = try XCTUnwrap(DepthScaleCalculator.sceneScale(
            centerDepthsMeters: samples,
            focalLengthX: 3000,
            focalLengthY: 3000,
            referenceWidth: 4032,
            referenceHeight: 3024,
            isRotated90: false
        ))
        XCTAssertEqual(landscape.distanceCm, 30.0)
        XCTAssertEqual(landscape.frameWidthCm, 40.3)
        XCTAssertEqual(landscape.frameHeightCm, 30.2)
        XCTAssertTrue(landscape.isValid)

        // Portrait EXIF orientation (5..8) swaps horizontal and vertical frame dimensions.
        let portrait = try XCTUnwrap(DepthScaleCalculator.sceneScale(
            centerDepthsMeters: samples,
            focalLengthX: 3000,
            focalLengthY: 3000,
            referenceWidth: 4032,
            referenceHeight: 3024,
            isRotated90: true
        ))
        XCTAssertEqual(portrait.distanceCm, 30.0)
        XCTAssertEqual(portrait.frameWidthCm, 30.2)
        XCTAssertEqual(portrait.frameHeightCm, 40.3)
    }

    func testRejectsTooFewOrOutOfRangeSamples() {
        XCTAssertNil(DepthScaleCalculator.sceneScale(
            centerDepthsMeters: Array(repeating: 0.30, count: 10),
            focalLengthX: 3000, focalLengthY: 3000, referenceWidth: 4032, referenceHeight: 3024
        ))
        XCTAssertNil(DepthScaleCalculator.sceneScale(
            centerDepthsMeters: Array(repeating: 3.5, count: 32),
            focalLengthX: 3000, focalLengthY: 3000, referenceWidth: 4032, referenceHeight: 3024
        ))
        XCTAssertNil(DepthScaleCalculator.sceneScale(
            centerDepthsMeters: Array(repeating: 0.30, count: 32),
            focalLengthX: 0, focalLengthY: 3000, referenceWidth: 4032, referenceHeight: 3024
        ))
    }
}
