import Foundation
import XCTest
import BakerNutrition
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import BakerFoodFacts

/// Replies from a script; records requests. Never touches the network.
final class ScriptedTransport: FoodFactsTransport, @unchecked Sendable {
    enum Reply { case http(Int, Data), failure(FoodFactsError) }
    private let lock = NSLock()
    private var replies: [Reply]
    private var requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let reply: Reply = lock.withLock {
            requests.append(request)
            return replies.isEmpty ? .failure(.offline) : replies.removeFirst()
        }
        switch reply {
        case let .http(status, body):
            return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        case let .failure(error):
            throw error
        }
    }

    var recorded: [URLRequest] { lock.withLock { requests } }
}

func fixture(_ name: String) -> Data {
    let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures")!
    return try! Data(contentsOf: url)
}

final class OpenFoodFactsClientTests: XCTestCase {
    private let spreadCode = GTIN(entered: "4006381333931")!

    private func lookup(_ replies: [ScriptedTransport.Reply], gtin: GTIN? = nil) async throws -> (FoodFactsLookup, ScriptedTransport) {
        let transport = ScriptedTransport(replies)
        let client = OpenFoodFactsClient(transport: transport, appVersion: "1.2.3")
        return (try await client.lookup(gtin ?? spreadCode), transport)
    }

    private func product(_ name: String, gtin: GTIN? = nil) async throws -> FoodFactsProduct {
        let (result, _) = try await lookup([.http(200, fixture(name))], gtin: gtin)
        guard case let .found(product) = result else {
            XCTFail("expected a product")
            throw FoodFactsError.invalidResponse
        }
        return product
    }

    func testRequestSendsOnlyTheBarcodeWithFieldsAndUserAgent() async throws {
        let (_, transport) = try await lookup([.http(200, fixture("spread"))], gtin: GTIN(entered: "036000291452"))
        let request = try XCTUnwrap(transport.recorded.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.url?.absoluteString,
                       "https://world.openfoodfacts.org/api/v2/product/0036000291452?fields=code,product_name,product_name_en,brands,nutriments,serving_size,serving_quantity,quantity")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "baker/1.2.3 (https://github.com/brandraft/baker-ios)")
        XCTAssertNil(request.httpBody)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testCompleteProductMapsPer100gNutrientsAndServing() async throws {
        let product = try await product("spread")
        XCTAssertEqual(product.name, "Hazelnut cocoa spread", "English name first")
        XCTAssertEqual(product.brand, "Example Foods")
        XCTAssertEqual(product.nutrients[.energy], 545, "kcal used directly")
        XCTAssertEqual(product.nutrients[.protein], 7.1)
        XCTAssertEqual(product.nutrients[.carbs], 55.2)
        XCTAssertEqual(product.nutrients[.fat], 32.4)
        XCTAssertEqual(product.nutrients[.fiber], 0, "a stated zero is kept")
        XCTAssertEqual(product.nutrients[.sugars], 51.7)
        XCTAssertEqual(product.nutrients[.addedSugars], 48.5)
        XCTAssertEqual(product.nutrients[.saturatedFat], 9.8)
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.sodium]), 50, accuracy: 1e-9, "sodium g → mg, preferred over salt")
        XCTAssertNil(product.nutrients[.transFat], "absent stays unknown")
        XCTAssertEqual(product.portions, [FoodPortion(label: "1 serving", grams: 15)])
        XCTAssertFalse(product.isLiquid)
        XCTAssertTrue(product.isComplete)
    }

    func testLiquidTreats100mlAs100g() async throws {
        let product = try await product("drink", gtin: GTIN(entered: "5449000000996"))
        XCTAssertTrue(product.isLiquid)
        XCTAssertEqual(product.portions, [FoodPortion(label: "1 serving", grams: 330)], "string serving_quantity in ml")
        XCTAssertEqual(product.servingText, "1 can (330 ml)")
        XCTAssertEqual(product.nutrients[.energy], 42)
        XCTAssertEqual(product.nutrients[.sodium], 0, "salt 0 → sodium 0")
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.caffeine]), 9.6, accuracy: 1e-9)
        XCTAssertTrue(product.isComplete, "a stated 0 g protein and fat still counts")
        XCTAssertEqual(product.brand, "Example Cola")
    }

    func testKilojoulesSaltAndVitaminsConvertAndMissingProteinIsIncomplete() async throws {
        let product = try await product("incomplete", gtin: GTIN(entered: "036000291452"))
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.energy]), 1966 / 4.184, accuracy: 1e-9)
        XCTAssertEqual(product.nutrients[.fat], 17.5, "decimal comma in a string value")
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.sodium]), 320, accuracy: 1e-9, "salt 0.8 g / 2.5 → 320 mg")
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.calcium]), 120, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.iron]), 2.5, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.vitaminD]), 2.5, accuracy: 1e-9, "g → mcg")
        XCTAssertEqual(try XCTUnwrap(product.nutrients[.vitaminA]), 150, accuracy: 1e-9)
        XCTAssertNil(product.nutrients[.vitaminC], "negative values are dropped")
        XCTAssertNil(product.nutrients[.alcohol], "% vol is not grams")
        XCTAssertNil(product.nutrients[.protein])
        XCTAssertNil(product.brand, "a blank brand is no brand")
        XCTAssertEqual(product.portions, [], "a serving without a weight is not a portion")
        XCTAssertFalse(product.isComplete)
    }

    func testNotFoundAsStatusZeroOr404() async throws {
        let (status0, _) = try await lookup([.http(200, fixture("not-found"))])
        XCTAssertEqual(status0, .notFound)
        let (missing, _) = try await lookup([.http(404, fixture("not-found"))])
        XCTAssertEqual(missing, .notFound)
        let (noProduct, _) = try await lookup([.http(200, Data(#"{"status":1}"#.utf8))])
        XCTAssertEqual(noProduct, .notFound)
    }

    func testStatusesAndTransportFailuresMapToErrors() async {
        let cases: [(ScriptedTransport.Reply, FoodFactsError)] = [
            (.http(429, Data()), .rateLimited),
            (.http(500, Data()), .unavailable(status: 500)),
            (.http(503, Data("<html>".utf8)), .unavailable(status: 503)),
            (.http(403, Data()), .unavailable(status: 403)),
            (.http(200, Data("<html>maintenance</html>".utf8)), .invalidResponse),
            (.failure(.offline), .offline),
            (.failure(.timedOut), .timedOut),
        ]
        for (reply, expected) in cases {
            do {
                _ = try await lookup([reply])
                XCTFail("expected \(expected)")
            } catch {
                XCTAssertEqual(error as? FoodFactsError, expected)
            }
        }
    }

    func testURLErrorsMapToOfflineAndTimeout() {
        XCTAssertEqual(URLSessionFoodFactsTransport.map(URLError(.timedOut)), .timedOut)
        XCTAssertEqual(URLSessionFoodFactsTransport.map(URLError(.notConnectedToInternet)), .offline)
        XCTAssertEqual(URLSessionFoodFactsTransport.map(URLError(.cannotFindHost)), .offline)
        XCTAssertEqual(URLSessionFoodFactsTransport.map(URLError(.badServerResponse)), .unavailable(status: nil))
        XCTAssertEqual(URLSessionFoodFactsTransport.defaultTimeout, 8)
    }

    func testVolumeDetection() {
        XCTAssertTrue(FoodFactsProduct.isVolume("330 ml"))
        XCTAssertTrue(FoodFactsProduct.isVolume("1 bottle (1.5 L)"))
        XCTAssertTrue(FoodFactsProduct.isVolume("25cl"))
        XCTAssertTrue(FoodFactsProduct.isVolume("12 fl oz"))
        XCTAssertFalse(FoodFactsProduct.isVolume("400 g"))
        XCTAssertFalse(FoodFactsProduct.isVolume("2 biscuits"))
    }
}
