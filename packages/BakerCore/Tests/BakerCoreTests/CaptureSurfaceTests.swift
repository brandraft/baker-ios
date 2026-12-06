import XCTest
import BakerFoodFacts
import BakerNutrition
@testable import BakerCore

/// The one capture surface: entry modes, mode switching by tap and swipe, what each mode shows,
/// what a barcode or label result does, and the strip's geometry.
final class CaptureSurfaceTests: XCTestCase {
    private let gtin = GTIN(entered: FoodFactsDevFixtures.foundCode)!
    private var product: FoodFactsProduct {
        FoodFactsProduct(gtin: gtin, name: "Peanut butter", brand: nil,
                         nutrients: NutrientProfile([.energy: 588, .protein: 24, .carbs: 20, .fat: 50]))
    }
    private var food: Food {
        Food(id: "custom:1", name: "Granola", category: "custom", source: "user",
             nutrients: NutrientProfile([.energy: 400, .protein: 10, .carbs: 60, .fat: 12]), portions: [])
    }

    // MARK: Entry points

    func testEachEntryPointOpensInItsMode() {
        XCTAssertEqual(CaptureSurfaceState(entry: .today).mode, .photo, "Today's camera opens in Photo")
        XCTAssertEqual(CaptureSurfaceState(entry: .todayBarcode).mode, .barcode, "the dock's barcode glyph opens Barcode")
        XCTAssertEqual(CaptureSurfaceState(entry: .todayBarcode).modes, [.photo, .barcode])
        XCTAssertEqual(CaptureSurfaceState(entry: .hub(.photo)).mode, .photo)
        XCTAssertEqual(CaptureSurfaceState(entry: .hub(.barcode)).mode, .barcode)
        XCTAssertEqual(CaptureSurfaceState(entry: .hub(.label)).mode, .label)
        XCTAssertEqual(CaptureSurfaceState(entry: .foodForm).mode, .label, "the form's Scan label opens in Label")
        XCTAssertEqual(CaptureSurfaceState(entry: .changeFood).mode, .label, "Change food's Scan the label opens in Label")
    }

    func testModesOnOffer() {
        XCTAssertEqual(CaptureSurfaceState(entry: .today).modes, [.photo, .barcode])
        XCTAssertEqual(CaptureSurfaceState(entry: .hub(.label)).modes, [.label])
        XCTAssertEqual(CaptureSurfaceState(entry: .foodForm).modes, [.label], "a reading for the form is a label, never a meal photo")
        XCTAssertEqual(CaptureSurfaceState(entry: .changeFood).modes, [.barcode, .label], "changing an item's food takes a packet or a label, not another meal photo")
        let noDiary = CaptureSurfaceState(entry: .hub(.barcode), canReadPackets: false)
        XCTAssertEqual(noDiary.modes, [.photo], "without a diary there is nowhere to save a packet's food")
        XCTAssertEqual(noDiary.mode, .photo)
    }

    // MARK: Switching

    func testTappingAModeSwitchesOnceAndReportsTheChange() {
        var state = CaptureSurfaceState(entry: .today)
        XCTAssertTrue(state.select(.barcode))
        XCTAssertEqual(state.mode, .barcode)
        XCTAssertFalse(state.select(.barcode), "the active mode is not a change: no haptic")
        XCTAssertFalse(state.select(.label), "Label is not a top-level mode on the main camera")
        XCTAssertEqual(state.index, 1)
        var form = CaptureSurfaceState(entry: .foodForm)
        XCTAssertFalse(form.select(.photo), "a mode not on offer is ignored")
        XCTAssertEqual(form.mode, .label)
    }

    func testSwipingLeftBringsTheNextModeAndTheEndsDoNotWrap() {
        var state = CaptureSurfaceState(entry: .today)
        XCTAssertFalse(state.swipe(dx: 80, dy: 0), "nothing before Photo")
        XCTAssertTrue(state.swipe(dx: -80, dy: 4))
        XCTAssertEqual(state.mode, .barcode)
        XCTAssertFalse(state.swipe(dx: -200, dy: 0), "nothing after Barcode")
        XCTAssertTrue(state.swipe(dx: 120, dy: 0))
        XCTAssertEqual(state.mode, .photo)
    }

    func testShortOrMostlyVerticalDragsNeverSwitch() {
        let state = CaptureSurfaceState(entry: .hub(.barcode))
        XCTAssertNil(state.swipeTarget(dx: 43, dy: 0), "shorter than the swipe distance")
        XCTAssertEqual(state.swipeTarget(dx: 44, dy: 0), .photo)
        XCTAssertNil(state.swipeTarget(dx: 60, dy: 50), "a diagonal drag is not a swipe")
        XCTAssertNil(state.swipeTarget(dx: 10, dy: 300), "a downward dismiss stays a dismiss")
        XCTAssertEqual(state.swipeTarget(dx: 90, dy: 60), .photo, "1.5× more sideways than vertical counts")
    }

    func testBarcodeMissingSwitchesToLabelInPlaceCarryingTheBarcode() {
        var state = CaptureSurfaceState(entry: .hub(.barcode))
        let draft = CustomFoodDraft(barcode: GTIN(entered: FoodFactsDevFixtures.notFoundCode))
        XCTAssertTrue(state.readLabel(startingFrom: draft))
        XCTAssertEqual(state.mode, .label)
        XCTAssertEqual(state.labelDraft, draft)
        XCTAssertNil(state.swipeTarget(dx: -120, dy: 0), "swipes are ignored when Label is outside the main mode strip")
        XCTAssertNil(state.swipeTarget(dx: 120, dy: 0))
        let reading = NutritionLabelParser.parse(FoodFactsDevFixtures.usLabelLines)
        let filled = state.draft(applying: reading)
        XCTAssertEqual(filled.barcode, draft.barcode, "New food keeps the barcode")
        XCTAssertEqual(filled.values[.energy], "230", "and opens with the label's values")
        XCTAssertTrue(state.select(.photo))
        XCTAssertEqual(state.labelDraft, CustomFoodDraft(), "leaving Label drops the carried draft")
        var photoOnly = CaptureSurfaceState(entry: .today, canReadPackets: false)
        XCTAssertFalse(photoOnly.readLabel(startingFrom: draft))
    }

    // MARK: What each mode shows

    func testWhatEachModeShows() {
        XCTAssertTrue(CaptureMode.photo.hasShutter)
        XCTAssertFalse(CaptureMode.barcode.hasShutter, "Barcode is live and shutterless")
        XCTAssertTrue(CaptureMode.label.hasShutter)
        XCTAssertEqual(CaptureMode.allCases.filter(\.showsLibrary), [.photo, .label])
        XCTAssertEqual(CaptureMode.allCases.filter(\.showsSearch), [.photo])
        XCTAssertEqual(CaptureMode.allCases.filter(\.showsProvider), [.photo], "only a photo can leave the phone")
        XCTAssertEqual(CaptureMode.allCases.filter(\.showsTypeNumber), [.barcode])
        XCTAssertEqual(CaptureMode.allCases.filter(\.showsOnPhone), [.label])
        XCTAssertEqual(CaptureMode.allCases.filter(\.readsBarcodes), [.photo, .barcode])
        XCTAssertEqual(CaptureMode.allCases.filter(\.showsPlateGuide), [.photo])
        XCTAssertEqual(CaptureMode.allCases.map(\.titleKey), ["camera.photoMode", "camera.barcodeMode", "camera.labelMode"])
        for mode in CaptureMode.allCases {
            XCTAssertNotEqual(BakerLocalization().text(mode.titleKey), mode.titleKey, "\(mode) has a word in the strip")
        }
    }

    // MARK: Results

    func testScannedBarsRaiseTheCardAndTypedNumbersOpenTheirAnswer() {
        let found = BarcodeLookupModel.State.result(gtin, .found(product))
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: found, typed: false, mode: .barcode), .showCard)
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: found, typed: true, mode: .barcode), .openFound(product))
        let incomplete = BarcodeLookupModel.State.result(gtin, .incomplete(product))
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: incomplete, typed: false, mode: .barcode), .showCard)
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: incomplete, typed: true, mode: .barcode), .openMissing(gtin, .incomplete(product)))
        let missing = BarcodeLookupModel.State.result(gtin, .notFound)
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: missing, typed: false, mode: .barcode), .openMissing(gtin, .notFound))
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: .result(gtin, .saved(food)), typed: false, mode: .barcode), .logSaved(food))
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: .result(gtin, .failed(.offline)), typed: true, mode: .barcode), .shake)
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: .invalidCode, typed: true, mode: .barcode), .shake)
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: .looking(gtin), typed: false, mode: .barcode), .none)
        XCTAssertEqual(CaptureBarcodeReaction.reaction(to: .idle, typed: false, mode: .barcode), .none)
    }

    func testPhotoModeOnlyEverRaisesTheCard() {
        for result in [BarcodeLookupResult.found(product), .notFound, .saved(food), .failed(.timedOut)] {
            XCTAssertEqual(CaptureBarcodeReaction.reaction(to: .result(gtin, result), typed: false, mode: .photo), .showCard)
        }
    }

    func testTheCardOpensWhatItShows() {
        XCTAssertEqual(CaptureBarcodeReaction.cardAction(gtin, .found(product)), .openFound(product), "+ Add keeps the hand-off to the portion sheet")
        XCTAssertEqual(CaptureBarcodeReaction.cardAction(gtin, .saved(food)), .logSaved(food))
        XCTAssertEqual(CaptureBarcodeReaction.cardAction(gtin, .notFound), .openMissing(gtin, .notFound))
        XCTAssertEqual(CaptureBarcodeReaction.cardAction(gtin, .failed(.offline)), .openMissing(gtin, .failed(.offline)))
    }

    // MARK: Strip

    func testDebugRoutesOpenTheCameraInTheirMode() {
        XCTAssertEqual(FoodSearchStage.cameraPlate.captureMode, .photo)
        XCTAssertEqual(FoodSearchStage.cameraDetected.captureMode, .photo)
        XCTAssertEqual(FoodSearchStage.typeNumber.captureMode, .barcode)
        XCTAssertEqual(FoodSearchStage.barcodeScan.captureMode, .barcode)
        XCTAssertEqual(FoodSearchStage.barcodeNotFound.captureMode, .barcode)
        XCTAssertEqual(FoodSearchStage.labelRead.captureMode, .label)
        XCTAssertNil(FoodSearchStage.labelScan.captureMode, "LabelScan is the prefilled form, not the camera")
        XCTAssertNil(FoodSearchStage.recents.captureMode)
        XCTAssertTrue(FoodSearchStage.typeNumber.opensKeypad)
        XCTAssertFalse(FoodSearchStage.barcodeScan.opensKeypad, "BarcodeScan reads the packet's bars")
    }
}
