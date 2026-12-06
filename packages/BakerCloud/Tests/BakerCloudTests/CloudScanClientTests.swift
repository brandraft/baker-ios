import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import BakerNutrition
import XCTest
@testable import BakerCloud

final class CloudScanClientTests: XCTestCase {
    struct Tokens: CloudScanTokenProviding {
        let value: String?
        func signedTransaction() async throws -> String? { value }
    }
    struct Transport: CloudScanHTTPTransport {
        let status: Int
        let data: Data
        let headers: [String: String]?
        let check: @Sendable (URLRequest) -> Void
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            check(request)
            return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }

    private let validResponse = #"{"result":{"plate_scale":"24cm plate","dish":"rice","total_grams_anchor":30,"total_kcal_anchor":39,"items":[{"description":"rice","grams":30,"household":null,"kcal":39,"protein_g":0.8,"carb_g":8.4,"fat_g":0.1,"alcohol_g":0,"confidence":0.8}]}}"#
    private let expectedItem = PerceivedItem(
        description: "rice",
        grams: 30,
        household: nil,
        confidence: 0.8,
        nutrition: NutritionValues(calories: 39, protein: 0.8, carbs: 8.4, fat: 0.1)
    )

    func client(status: Int = 200, body: String = "", headers: [String: String]? = nil, token: String? = "test-jws",
                check: @escaping @Sendable (URLRequest) -> Void = { _ in }) -> CloudScanClient {
        CloudScanClient(baseURL: URL(string: "https://example.com")!, tokens: Tokens(value: token),
                        transport: Transport(status: status, data: Data(body.utf8), headers: headers, check: check))
    }

    func testPhotoAndTextUseV3PerceptionContract() async throws {
        for (input, key, value) in [(PerceptionInput.photo(Data([255, 216, 255])), "photo", "/9j/"),
                                    (.description("  rice  "), "description", "rice")] {
            let service = client(body: validResponse, headers: ["x-baker-model": "claude-haiku-5-5"]) { request in
                XCTAssertEqual(request.httpMethod, "POST")
                XCTAssertEqual(request.url?.path, "/v1/scan")
                XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-jws")
                XCTAssertEqual(try? JSONDecoder().decode([String: String].self, from: request.httpBody!),
                               [key: value, "promptSchemaVersion": PerceptionPrompt.schemaVersion])
            }
            let result = try await service.perceive(input)
            XCTAssertEqual(result, CloudScanClient.Result(outcome: .items([expectedItem], dish: "rice"), model: "claude-haiku-5-5"))
        }

        let scale = SceneScale(distanceCm: 31, frameWidthCm: 22.5, frameHeightCm: 16.9)
        let scaledService = client(body: validResponse, headers: ["x-baker-model": "claude-haiku-5-5"]) { request in
            let json = try? JSONValue(data: request.httpBody!)
            XCTAssertEqual(json?["promptSchemaVersion"], .string(PerceptionPrompt.schemaVersion))
            XCTAssertEqual(json?["photo"], .string("/9j/"))
            XCTAssertEqual(json?["sceneScale"]?["distanceCm"], .number(31))
            XCTAssertEqual(json?["sceneScale"]?["frameWidthCm"], .number(22.5))
            XCTAssertEqual(json?["sceneScale"]?["frameHeightCm"], .number(16.9))
        }
        _ = try await scaledService.perceive(.photo(Data([255, 216, 255]), scale: scale))

        let fallback = try await client(body: validResponse).perceive(.description("rice"))
        XCTAssertEqual(fallback.model, "cloud")
    }

    func testResponseValidationAndHTTPFailures() async {
        let cases: [(Int, String, CloudScanError)] = [
            (200, #"{"error":"NOT_FOOD"}"#, .notFood),
            (200, #"{"items":[{"description":"rice","grams":30}]}"#, .invalidOutput),
            (200, "malformed", .invalidOutput), (401, "", .unauthorized), (402, "", .subscriptionRequired),
            (429, "", .rateLimited), (503, "", .temporarilyUnavailable), (400, "", .invalidInput),
            (418, "", .http(status: 418, code: nil))
        ]
        for (status, body, expected) in cases {
            do { _ = try await client(status: status, body: body).perceive(.description("rice")); XCTFail("Expected rejection") }
            catch { XCTAssertEqual(error as? CloudScanError, expected) }
        }
    }

    func testMissingEntitlementAndBadInputNeverSend() async {
        let service = client(token: nil) { _ in XCTFail("Sent without authorization") }
        for (input, expected) in [(PerceptionInput.description("rice"), CloudScanError.subscriptionRequired),
                                  (.description("  "), .invalidInput), (.photo(Data()), .invalidInput)] {
            do { _ = try await service.perceive(input); XCTFail("Expected rejection") }
            catch { XCTAssertEqual(error as? CloudScanError, expected) }
        }
    }
}
