import XCTest
@testable import BakerNutrition

final class GTINTests: XCTestCase {
    func testEAN13StaysAndIsChecked() {
        XCTAssertEqual(GTIN(scanned: "4006381333931", symbology: .ean13)?.value, "4006381333931")
        XCTAssertNil(GTIN(scanned: "4006381333932", symbology: .ean13), "wrong check digit")
        XCTAssertNil(GTIN(scanned: "400638133393", symbology: .ean13), "wrong length")
    }

    func testUPCABecomesEAN13WithALeadingZero() {
        XCTAssertEqual(GTIN(scanned: "036000291452", symbology: .upcA)?.value, "0036000291452")
        XCTAssertEqual(GTIN(entered: "036000291452")?.value, "0036000291452")
        // Scanners that report UPC-A as EAN-13 give the same key.
        XCTAssertEqual(GTIN(scanned: "0036000291452", symbology: .ean13), GTIN(entered: "036000291452"))
        XCTAssertNil(GTIN(entered: "036000291453"))
    }

    func testEAN8IsZeroPadded() {
        XCTAssertEqual(GTIN(scanned: "96385074", symbology: .ean8)?.value, "0000096385074")
        XCTAssertEqual(GTIN(entered: "9638 5074")?.value, "0000096385074")
        XCTAssertNil(GTIN(scanned: "96385075", symbology: .ean8))
    }

    func testUPCEExpandsToUPCA() {
        // 0 425261 check 4 expands to 042100005264.
        XCTAssertEqual(GTIN.expandUPCE("04252614"), "042100005264")
        XCTAssertEqual(GTIN.expandUPCE("0425261"), "042100005264")
        XCTAssertEqual(GTIN.expandUPCE("425261"), "042100005264")
        XCTAssertNil(GTIN.expandUPCE("04252615"), "check digit must match the expansion")
        XCTAssertNil(GTIN.expandUPCE("24252614"), "number system is 0 or 1")
        XCTAssertEqual(GTIN(scanned: "04252614", symbology: .upcE)?.value, "0042100005264")
        // Each last-digit rule.
        XCTAssertEqual(GTIN.expandUPCE("0123450"), "012000003455")
        XCTAssertEqual(GTIN.expandUPCE("0123453"), "012300000451")
        XCTAssertEqual(GTIN.expandUPCE("0123454"), "012340000053")
        XCTAssertEqual(GTIN.expandUPCE("0123457"), "012345000072")
    }

    func testEnteredEightDigitsPreferEAN8ThenUPCE() {
        XCTAssertEqual(GTIN(entered: "04252614")?.value, "0042100005264", "not a valid EAN-8, so UPC-E")
        // Valid as both; a typed number is read as EAN-8 (scans carry their symbology).
        XCTAssertEqual(GTIN(entered: "01234565")?.value, "0000001234565")
    }

    func testGTIN14AndJunk() {
        XCTAssertEqual(GTIN(entered: "04006381333931")?.value, "4006381333931", "a padded GTIN-13")
        XCTAssertEqual(GTIN(entered: "10012345678902")?.value, "10012345678902")
        XCTAssertNil(GTIN(entered: "12345"))
        XCTAssertNil(GTIN(entered: "40063813339x1"))
        XCTAssertNil(GTIN(entered: ""))
        XCTAssertEqual(GTIN(entered: "4006-3813-3393-1")?.value, "4006381333931")
    }

    func testOpenFoodFactsCode() {
        XCTAssertEqual(GTIN(entered: "4006381333931")?.openFoodFactsCode, "4006381333931")
        XCTAssertEqual(GTIN(entered: "036000291452")?.openFoodFactsCode, "0036000291452")
        XCTAssertEqual(GTIN(entered: "96385074")?.openFoodFactsCode, "96385074")
    }
}
