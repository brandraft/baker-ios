import Foundation
import BakerFoodFacts
import BakerNutrition
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Offline Open Food Facts answers and label OCR for dev routes, screenshots and UI tests. Dev
/// builds never reach the network: every other barcode is "not found".
public enum FoodFactsDevFixtures {
    /// A complete product (crunchy peanut butter, 32 g serving).
    public static let foundCode = "5012345678900"
    /// Not in Open Food Facts.
    public static let notFoundCode = "5012345678917"
    /// In Open Food Facts without protein: completes from the label.
    public static let incompleteCode = "5012345678924"
    /// Answers 429.
    public static let rateLimitedCode = "5012345678931"
    /// No connection: the network refuses, as offline.
    public static let offlineCode = "5012345678948"

    public static let foundProduct = """
    {"code":"5012345678900","status":1,"status_verbose":"product found","product":{
      "code":"5012345678900","product_name":"Peanut butter, crunchy","brands":"Sample Pantry",
      "quantity":"340 g","serving_size":"2 tbsp (32 g)","serving_quantity":32,
      "nutriments":{"energy-kcal_100g":588,"energy_100g":2460,"proteins_100g":24,"carbohydrates_100g":20,
        "fat_100g":50,"saturated-fat_100g":10,"fiber_100g":8,"sugars_100g":6,"salt_100g":1.08,"sodium_100g":0.43}}}
    """

    public static let incompleteProduct = """
    {"code":"5012345678924","status":1,"status_verbose":"product found","product":{
      "code":"5012345678924","product_name":"Oat and honey granola bar","brands":"Sample Pantry",
      "serving_size":"1 bar (40 g)","serving_quantity":40,
      "nutriments":{"energy_100g":1880,"fat_100g":17,"carbohydrates_100g":64}}}
    """

    /// The dev transport: fixture products by barcode, 429 for the rate-limited code, 404 otherwise.
    public struct Transport: FoodFactsTransport {
        public init() {}

        public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            try await Task.sleep(nanoseconds: 300_000_000)
            let code = request.url?.lastPathComponent ?? ""
            let (status, body): (Int, String)
            if code == offlineCode { throw FoodFactsError.offline }
            switch code {
            case foundCode: (status, body) = (200, foundProduct)
            case incompleteCode: (status, body) = (200, incompleteProduct)
            case rateLimitedCode: (status, body) = (429, "")
            default: (status, body) = (404, #"{"code":"\#(code)","status":0,"status_verbose":"product not found"}"#)
            }
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    /// A US Nutrition Facts panel as Vision returns it, row by row (granola, 2/3 cup = 55 g).
    public static let usLabelLines = [
        "Nutrition Facts",
        "8 servings per container",
        "Serving size  2/3 cup (55g)",
        "Amount per serving",
        "Calories  230",
        "% Daily Value*",
        "Total Fat 8g  10%",
        "Saturated Fat 1g  5%",
        "Trans Fat Og",
        "Cholesterol Omg  0%",
        "Sodium 160mg  7%",
        "Total Carbohydrate 37g  13%",
        "Dietary Fiber 4g  14%",
        "Total Sugars 12g",
        "Includes 10g Added Sugars  20%",
        "Protein 3g",
        "Vitamin D 2mcg 10%  Calcium 260mg 20%",
        "Iron 8mg  45%",
        "Potassium 240mg  6%",
    ]
}
