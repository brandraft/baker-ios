import Foundation
import BakerNutrition
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Anonymous product payload uploaded to baker's barcode database when a user saves a barcoded food.
public struct BarcodeFoodSubmission: Codable, Equatable, Sendable {
    public let name: String
    public let brand: String?
    public let servingText: String?
    public let servingGrams: Double?
    public let isLiquid: Bool
    public let nutrients: [String: Double]

    public init(
        name: String,
        brand: String? = nil,
        servingText: String? = nil,
        servingGrams: Double? = nil,
        isLiquid: Bool = false,
        nutrients: NutrientProfile
    ) {
        self.name = name
        self.brand = brand
        self.servingText = servingText
        self.servingGrams = servingGrams
        self.isLiquid = isLiquid
        var map: [String: Double] = [:]
        for (key, value) in nutrients.values where value.isFinite && value >= 0 {
            map[key.rawValue] = value
        }
        self.nutrients = map
    }
}

/// Looks up and contributes barcode foods via baker's Cloudflare Worker (`/v1/barcode/{gtin}`).
public struct BakerBarcodeClient: Sendable {
    private struct LookupEnvelope: Decodable {
        let found: Bool
        let source: String?
        let product: ProductPayload?
    }

    private struct ProductPayload: Decodable {
        let gtin: String?
        let name: String?
        let brand: String?
        let servingText: String?
        let servingGrams: Double?
        let isLiquid: Bool?
        let nutrients: [String: Double]?
    }

    private let baseURL: URL
    private let transport: FoodFactsTransport
    private let userAgent: String

    public init(baseURL: URL, appVersion: String, transport: FoodFactsTransport = URLSessionFoodFactsTransport()) {
        self.baseURL = baseURL
        self.transport = transport
        self.userAgent = "baker/\(appVersion)"
    }

    public func lookupRequest(for gtin: GTIN) -> URLRequest {
        let url = baseURL.appendingPathComponent("v1/barcode/\(gtin.value)")
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func contributeRequest(for gtin: GTIN, submission: BarcodeFoodSubmission) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("v1/barcode/\(gtin.value)")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        request.httpBody = try encoder.encode(submission)
        return request
    }

    public func lookup(_ gtin: GTIN) async throws -> FoodFactsLookup {
        let (data, http) = try await transport.send(lookupRequest(for: gtin))
        switch http.statusCode {
        case 200..<300:
            return try Self.parse(data, gtin: gtin)
        case 404:
            if let envelope = try? JSONDecoder().decode(LookupEnvelope.self, from: data), envelope.found == false {
                return .notFound
            }
            // A 404 without `{ "found": false }` indicates an unrouted endpoint rather than a missing barcode.
            throw FoodFactsError.unavailable(status: 404)
        case 429:
            throw FoodFactsError.rateLimited
        default:
            throw FoodFactsError.unavailable(status: http.statusCode)
        }
    }

    public func contribute(gtin: GTIN, submission: BarcodeFoodSubmission) async throws {
        let request = try contributeRequest(for: gtin, submission: submission)
        let (_, http) = try await transport.send(request)
        switch http.statusCode {
        case 200..<300:
            return
        case 429:
            throw FoodFactsError.rateLimited
        default:
            throw FoodFactsError.unavailable(status: http.statusCode)
        }
    }

    public static func parse(_ data: Data, gtin: GTIN) throws -> FoodFactsLookup {
        guard let envelope = try? JSONDecoder().decode(LookupEnvelope.self, from: data) else {
            throw FoodFactsError.invalidResponse
        }
        guard envelope.found, let payload = envelope.product else {
            return .notFound
        }
        var profile = NutrientProfile()
        if let rawNutrients = payload.nutrients {
            for (rawKey, value) in rawNutrients where value.isFinite && value >= 0 {
                if let key = NutrientKey(rawValue: rawKey) {
                    profile[key] = value
                }
            }
        }
        let portions: [FoodPortion]
        if let grams = payload.servingGrams, grams.isFinite, grams > 0, grams <= 5_000 {
            portions = [FoodPortion(label: FoodFactsProduct.servingLabel, grams: grams)]
        } else {
            portions = []
        }
        return .found(
            FoodFactsProduct(
                gtin: gtin,
                name: payload.name,
                brand: payload.brand,
                nutrients: profile,
                portions: portions,
                servingText: payload.servingText,
                isLiquid: payload.isLiquid ?? false,
                source: envelope.source.flatMap(ProductSource.init(rawValue:)) ?? .other
            )
        )
    }
}
