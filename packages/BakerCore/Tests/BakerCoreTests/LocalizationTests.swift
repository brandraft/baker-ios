import XCTest
@testable import BakerCore

final class LocalizationTests: XCTestCase {
    func testTypedKeysResolve() {
        XCTAssertGreaterThan(BakerLocalization.strings.count, 0)
        for key in BakerL10nKey.allCases {
            XCTAssertNotNil(BakerLocalization.strings[key.rawValue], "missing \(key.rawValue)")
        }
    }

    func testPlaceholdersAreWellFormed() {
        for (key, value) in BakerLocalization.strings {
            let opened = value.components(separatedBy: "{{").count - 1
            let closed = value.components(separatedBy: "}}").count - 1
            XCTAssertEqual(opened, closed, "Unbalanced placeholder in \(key)")
            XCTAssertEqual(placeholders(in: value).count, opened, "Malformed placeholder in \(key)")
        }
    }

    func testInterpolationFillsPlaceholders() {
        XCTAssertEqual(
            BakerLocalization().text(.dashboardCaloriesRemaining, values: ["count": "123"]),
            "123 calories left"
        )
    }

    func testDisplayPreferencesAndSummaryLabels() {
        let strings = BakerLocalization.shared
        for font in FontPreference.allCases {
            XCTAssertNotNil(BakerLocalization.strings["settings.font." + font.rawValue])
        }
        for size in TextSizePreference.allCases {
            XCTAssertNotNil(BakerLocalization.strings["settings.textSize." + size.rawValue])
        }
        XCTAssertEqual(strings.text("feLog.outbound"), "Cloud Scan")
        XCTAssertEqual(strings.text("today.referenceOf", values: ["target": 2000]), "of 2000 reference")
        XCTAssertEqual(strings.text("today.mealsCount", values: ["count": 3]), "3 logged")
        XCTAssertEqual(strings.text("training.exercisesCount", values: ["count": 4]), "4 exercises")
    }

    func testUnknownKeysFallBackToRawKey() {
        XCTAssertEqual(BakerLocalization().text("unknown.key"), "unknown.key")
    }

    private func placeholders(in value: String) -> [String] {
        let regex = try! NSRegularExpression(pattern: #"\{\{\s*([A-Za-z0-9_]+)\s*\}\}"#)
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        return regex.matches(in: value, range: range)
            .compactMap { match in
                Range(match.range(at: 1), in: value).map { String(value[$0]) }
            }
            .sorted()
    }
}
