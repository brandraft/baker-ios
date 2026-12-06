import XCTest
@testable import BakerCore

@MainActor
final class MealCameraRoutingTests: XCTestCase {
    func testPhotoProcessingWaitsForFoodSheetDismissalAndFinishesOnce() {
        let router = BakerRouter(sheet: .manualEntry(ManualEntryPayload()))
        router.dismissSheetThenCover(.scanProcessing(localImageID: "asset://photo"))
        XCTAssertNil(router.sheet)
        XCTAssertNil(router.cover, "A cover cannot present while its food sheet is closing")
        XCTAssertTrue(router.finishSheetDismissal())
        XCTAssertEqual(router.cover?.id, "scan-processing-asset://photo")
        XCTAssertFalse(router.finishSheetDismissal())
    }
    func testCancelledOrReplacedPresentationCannotOpenAStalePhoto() {
        let router = BakerRouter(sheet: .manualEntry(ManualEntryPayload()))
        router.dismissSheetThenCover(.scanProcessing(localImageID: "asset://photo"))
        router.dismissPresented()
        XCTAssertFalse(router.finishSheetDismissal())
        XCTAssertNil(router.cover)
        router.present(.manualEntry(ManualEntryPayload()))
        router.dismissSheetThenCover(.scanProcessing(localImageID: "asset://photo"))
        router.present(.editProfile)
        XCTAssertFalse(router.finishSheetDismissal())
        XCTAssertEqual(router.sheet, .editProfile)
    }
}
