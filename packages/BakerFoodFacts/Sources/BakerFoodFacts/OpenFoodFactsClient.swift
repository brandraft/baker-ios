import Foundation
import BakerNutrition
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What Open Food Facts knows about a barcode.
public enum FoodFactsLookup: Equatable, Sendable {
    case found(FoodFactsProduct)
    /// No product for this code (HTTP 404 or `status: 0`).
    case notFound
}

/// Looks up one barcode on Open Food Facts (`GET /api/v2/product/{code}` with a fields list).
/// Only the barcode number is sent; there is no account, key or cookie.
public struct OpenFoodFactsClient: Sendable {
    public static let baseURL = URL(string: "https://world.openfoodfacts.org/api/v2/product/")!
    public static let fields = [
        "code", "product_name", "product_name_en", "brands", "nutriments",
        "serving_size", "serving_quantity", "quantity",
    ]

    private let transport: FoodFactsTransport
    private let userAgent: String

    /// `appVersion` goes into the User-Agent Open Food Facts asks clients to send.
    public init(transport: FoodFactsTransport, appVersion: String) {
        self.transport = transport
        userAgent = "baker/\(appVersion) (https://github.com/brandraft/baker-ios)"
    }

    public func request(for gtin: GTIN) -> URLRequest {
        var components = URLComponents(url: Self.baseURL.appendingPathComponent(gtin.openFoodFactsCode), resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "fields", value: Self.fields.joined(separator: ","))]
        var request = URLRequest(url: components.url!)
        request.httpMethod = "GET"
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func lookup(_ gtin: GTIN) async throws -> FoodFactsLookup {
        let (data, http) = try await transport.send(request(for: gtin))
        switch http.statusCode {
        case 200..<300:
            return try Self.parse(data, gtin: gtin)
        case 404:
            return .notFound
        case 429:
            throw FoodFactsError.rateLimited
        default:
            throw FoodFactsError.unavailable(status: http.statusCode)
        }
    }

    /// Reads a v2 product response. `status: 0` or a missing product is not found.
    public static func parse(_ data: Data, gtin: GTIN) throws -> FoodFactsLookup {
        guard let json = try? JSONValue(data: data), case .object = json else { throw FoodFactsError.invalidResponse }
        if case let .number(status)? = json["status"], status == 0 { return .notFound }
        guard let product = json["product"], case .object = product else { return .notFound }
        return .found(FoodFactsProduct(gtin: gtin, product: product))
    }
}
