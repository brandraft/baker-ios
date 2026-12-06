import Foundation
import XCTest
@testable import BakerNutrition

final class BakerDigestTests: XCTestCase {
    func testKnownVectors() {
        XCTAssertEqual(BakerDigest.sha256Hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(BakerDigest.sha256Hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        XCTAssertEqual(BakerDigest.sha256Hex(Data(repeating: 0x61, count: 1_000)),
                       "41edece42d63e8d9bf515a9ba6932e1c20cbc9f5a5d134645adb5db1b9737ea3")
        XCTAssertEqual(BakerDigest.crc32(Data("123456789".utf8)), 0xCBF4_3926)
    }
}
