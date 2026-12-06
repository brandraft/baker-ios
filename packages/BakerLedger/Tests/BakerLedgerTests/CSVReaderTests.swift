import Foundation
import XCTest
@testable import BakerLedger

final class CSVReaderTests: XCTestCase {
    func testBOMQuotedTextNewlinesAndTrailingEmptyFields() throws {
        let text = "\u{FEFF}one,\"crème, 🍞\r\nline\n\"\"2\"\"\",,\r\n\"\",x,\nlast,"
        var reader = try CSVReader(Data(text.utf8))
        let first = try XCTUnwrap(reader.nextRecord())
        XCTAssertEqual(first.line, 1)
        XCTAssertEqual(first.fields, ["one", "crème, 🍞\r\nline\n\"2\"", "", ""])
        let next = try XCTUnwrap(reader.nextRecord())
        XCTAssertEqual(next.line, 4)
        XCTAssertEqual(next.fields, ["", "x", ""])
        XCTAssertEqual(try reader.nextRecord()?.fields, ["last", ""])
        XCTAssertNil(try reader.nextRecord())
    }

    func testBadSyntaxHasPhysicalLineAndByteColumn() {
        for (text, line, column) in [
            ("a,b\r\nc,\"x\ny\" ", 3, 3), ("🍞\"ab", 1, 5), ("ab\rX", 1, 3),
            ("a\n\"b\nc", 3, 2), ("a,\u{0}b", 1, 3), ("\"a\u{1}b\"", 1, 3),
        ] {
            XCTAssertThrowsError(try readAllRecords(text)) { error in
                XCTAssertEqual((error as? CSVReadError)?.line, line, text)
                XCTAssertEqual((error as? CSVReadError)?.column, column, text)
            }
        }
    }

    func testInvalidUTF8IsRefusedBeforeParsing() {
        let prefix = Data("\u{FEFF}a\r\n🍞,".utf8)
        for invalid: [UInt8] in [[0xFF], [0xC3, 0x28], [0xF0, 0x9F]] {
            XCTAssertThrowsError(try MacroFactorFoodLog.parse(prefix + invalid)) { error in
                XCTAssertEqual(error as? CSVReadError, CSVReadError(line: 2, column: 6, reason: "Invalid UTF-8."))
            }
        }
    }

    private func readAllRecords(_ text: String) throws {
        var reader = try CSVReader(Data(text.utf8))
        while try reader.nextRecord() != nil {}
    }
}
