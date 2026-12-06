import Foundation
import XCTest
import BakerNutrition
@testable import BakerFoodFacts
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private struct StubTransport: FoodFactsTransport {
    let handler: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await handler(request)
    }
}

final class BakerBarcodeClientTests: XCTestCase {
    private let baseURL = URL(string: "https://scan.example.test")!

    func testLookupParsesBakerUsdaAndOpenFoodFactsSources() async throws {
        let gtin = try XCTUnwrap(GTIN(entered: "049000006346"))
        let json = """
        {
          "found": true,
          "source": "usda_branded",
          "product": {
            "gtin": "0049000006346",
            "name": "Classic Cola",
            "brand": "Cola Co",
            "servingText": "1 can (355 ml)",
            "servingGrams": 355,
            "isLiquid": true,
            "nutrients": {
              "energy_kcal": 42,
              "protein_g": 0,
              "carbs_g": 10.6,
              "fat_g": 0,
              "sodium_mg": 11
            }
          }
        }
        """
        let client = BakerBarcodeClient(
            baseURL: baseURL,
            appVersion: "1.0.0",
            transport: StubTransport { request in
                XCTAssertEqual(request.httpMethod, "GET")
                XCTAssertEqual(request.url?.absoluteString, "https://scan.example.test/v1/barcode/0049000006346")
                return (Data(json.utf8), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }
        )
        guard case let .found(product) = try await client.lookup(gtin) else {
            return XCTFail("Expected product hit")
        }
        XCTAssertEqual(product.source, .usdaBranded)
        XCTAssertEqual(product.name, "Classic Cola")
        XCTAssertEqual(product.brand, "Cola Co")
        XCTAssertTrue(product.isLiquid)
        XCTAssertEqual(product.portions.first?.grams, 355)
        XCTAssertEqual(product.nutrients[.energy], 42)
        XCTAssertEqual(product.nutrients[.sodium], 11)
        XCTAssertTrue(product.isComplete)

        // Unknown future server source decodes conservatively as .other instead of throwing .invalidResponse.
        let futureSourceJSON = """
        {"found":true,"source":"uk_cofid","product":{"gtin":"0049000006346","name":"Future Food","nutrients":{"energy_kcal":100,"protein_g":5,"carbs_g":15,"fat_g":2}}}
        """
        guard case let .found(futureProduct) = try BakerBarcodeClient.parse(Data(futureSourceJSON.utf8), gtin: gtin) else {
            return XCTFail("Expected forward-compatible product decode")
        }
        XCTAssertEqual(futureProduct.source, .other)
    }

    func testLookupDistinguishesMissingBarcodeFromUnrouted404() async throws {
        let gtin = try XCTUnwrap(GTIN(entered: "5012345678917"))
        let notFoundClient = BakerBarcodeClient(
            baseURL: baseURL,
            appVersion: "1.0.0",
            transport: StubTransport { request in
                (Data(#"{"found":false}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
        )
        let lookup = try await notFoundClient.lookup(gtin)
        XCTAssertEqual(lookup, .notFound)

        let unroutedClient = BakerBarcodeClient(
            baseURL: baseURL,
            appVersion: "1.0.0",
            transport: StubTransport { request in
                (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!)
            }
        )
        do {
            _ = try await unroutedClient.lookup(gtin)
            XCTFail("Expected unavailable error for unrouted 404")
        } catch let error as FoodFactsError {
            XCTAssertEqual(error, .unavailable(status: 404))
        }
    }

    func testContributeSendsPostWithCanonicalPayload() async throws {
        let gtin = try XCTUnwrap(GTIN(entered: "5012345678917"))
        let submission = BarcodeFoodSubmission(
            name: "Granola",
            brand: "House",
            servingText: "2/3 cup (55 g)",
            servingGrams: 55,
            isLiquid: false,
            nutrients: NutrientProfile([.energy: 418, .protein: 5.5, .carbs: 67.3, .fat: 14.5])
        )
        let client = BakerBarcodeClient(
            baseURL: baseURL,
            appVersion: "1.0.0",
            transport: StubTransport { request in
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.url?.absoluteString, "https://scan.example.test/v1/barcode/5012345678917")
                let body = try XCTUnwrap(request.httpBody)
                let decoded = try JSONDecoder().decode(BarcodeFoodSubmission.self, from: body)
                XCTAssertEqual(decoded, submission)
                return (Data(#"{"status":"created"}"#.utf8), HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!)
            }
        )
        try await client.contribute(gtin: gtin, submission: submission)
    }
}
