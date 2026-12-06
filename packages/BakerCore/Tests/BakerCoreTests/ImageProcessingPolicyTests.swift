import XCTest
@testable import BakerCore

final class ImageProcessingPolicyTests: XCTestCase {
    func testLandscapeDownscaleCapsLongestSideAt1024() {
        let target = ImageProcessingPolicy.targetSize(for: .init(width: 4032, height: 3024))
        XCTAssertEqual(target.longestSide, 1024)
        XCTAssertEqual(target.width, 1024)
        // 3024/4032 * 1024 = 768
        XCTAssertEqual(target.height, 768)
    }

    func testPortraitDownscaleCapsHeight() {
        let target = ImageProcessingPolicy.targetSize(for: .init(width: 3024, height: 4032))
        XCTAssertEqual(target.height, 1024)
        XCTAssertEqual(target.width, 768)
    }

    func testImagesWithinCapAreUnchanged() {
        let source = ImageProcessingPolicy.PixelSize(width: 800, height: 600)
        XCTAssertEqual(ImageProcessingPolicy.targetSize(for: source), source)
        XCTAssertFalse(ImageProcessingPolicy.requiresDownscale(source))
    }

    func testExactlyCapIsNotDownscaled() {
        let source = ImageProcessingPolicy.PixelSize(width: 1024, height: 512)
        XCTAssertFalse(ImageProcessingPolicy.requiresDownscale(source))
        XCTAssertEqual(ImageProcessingPolicy.targetSize(for: source), source)
    }

    func testDegenerateSizesAreClampedToAtLeastOne() {
        let target = ImageProcessingPolicy.targetSize(for: .init(width: 0, height: 0))
        XCTAssertGreaterThanOrEqual(target.width, 1)
        XCTAssertGreaterThanOrEqual(target.height, 1)
    }

    func testPolicyConstants() {
        XCTAssertEqual(ImageProcessingPolicy.maxDimension, 1024)
        XCTAssertEqual(ImageProcessingPolicy.outputContentType, "image/jpeg")
        XCTAssertTrue(ImageProcessingPolicy.stripsAlpha)
    }
}
