import Foundation

public enum FoodBankError: Error, Equatable {
    case missingResource(String)
    case unsupportedFormat(Int)
    case duplicateFood(String)
    case malformed(String)
}

/// The bundled food bank: foods built from USDA FoodData Central by
/// tools/FoodBankBuilder, with an in-memory search index.
///
/// Loading parses about 4 MB of JSON and builds the index, so do it off the
/// main thread: `try await FoodBank.shared()` loads once and caches.
public struct FoodBank: Sendable {
    public let dataVersion: String
    public let foods: [Food]
    let index: FoodSearchIndex
    private let positionById: [String: Int]

    public init(foods: [Food], dataVersion: String) throws {
        var positions: [String: Int] = [:]
        positions.reserveCapacity(foods.count)
        for (position, food) in foods.enumerated() {
            guard positions.updateValue(position, forKey: food.id) == nil else {
                throw FoodBankError.duplicateFood(food.id)
            }
        }
        self.dataVersion = dataVersion
        self.foods = foods
        self.positionById = positions
        self.index = FoodSearchIndex(foods: foods)
    }

    /// Decodes the compact foodbank.json format (see foodbank-manifest.json `formatNotes`).
    /// Uses JSONSerialization rather than JSONDecoder: about twice as fast for this shape.
    public init(data: Data) throws {
        guard let file = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let format = number(file["format"]).map(Int.init) else {
            throw FoodBankError.malformed("root")
        }
        guard format == Self.supportedFormat else {
            throw FoodBankError.unsupportedFormat(format)
        }
        guard let dataVersion = file["dataVersion"] as? String,
              let nutrientNames = file["nutrients"] as? [String],
              let records = file["foods"] as? [[String: Any]] else {
            throw FoodBankError.malformed("root")
        }
        let keys = nutrientNames.map(NutrientKey.init(rawValue:))
        var foods: [Food] = []
        foods.reserveCapacity(records.count)
        for record in records {
            guard let id = record["i"] as? String,
                  let name = record["n"] as? String,
                  let category = record["c"] as? String,
                  let source = record["s"] as? String,
                  let values = record["v"] as? [Any],
                  let portions = record["p"] as? [[Any]] else {
                throw FoodBankError.malformed(record["i"] as? String ?? "food")
            }
            var nutrients: [NutrientKey: Double] = [:]
            for (position, value) in values.enumerated() where position < keys.count {
                if let key = keys[position], let amount = number(value) { nutrients[key] = amount }
            }
            foods.append(Food(
                id: id,
                name: name,
                aliases: record["a"] as? [String] ?? [],
                sourceName: record["u"] as? String,
                category: category,
                source: source,
                nutrients: NutrientProfile(nutrients),
                portions: try portions.map { pair in
                    guard pair.count == 2, let label = pair[0] as? String, let grams = number(pair[1]) else {
                        throw FoodBankError.malformed(id)
                    }
                    return FoodPortion(label: label, grams: grams)
                }
            ))
        }
        try self.init(foods: foods, dataVersion: dataVersion)
    }

    public static let supportedFormat = 1

    /// Loads the bank bundled with BakerNutrition. Prefer `shared()`.
    public static func loadBundled() throws -> FoodBank {
        try FoodBank(data: Data(contentsOf: try bundledURL("foodbank")))
    }

    /// The bank bundled with BakerNutrition, loaded once off the calling actor.
    public static func shared() async throws -> FoodBank {
        try await FoodBankLoader.shared.bank()
    }

    public static func bundledManifest() throws -> FoodBankManifest {
        try JSONDecoder().decode(FoodBankManifest.self, from: Data(contentsOf: try bundledURL("foodbank-manifest")))
    }

    static func bundledURL(_ name: String) throws -> URL {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "FoodBank") else {
            throw FoodBankError.missingResource(name)
        }
        return url
    }

    public func food(id: String) -> Food? {
        positionById[id].map { foods[$0] }
    }

    /// Nutrients for `grams` of the food with `id`, or nil if the bank does not have it.
    public func nutrients(for id: String, grams: Double) -> NutrientProfile? {
        food(id: id)?.nutrients(grams: grams)
    }

    /// Nutrients for `grams` of `food`: per-100 g × grams / 100.
    public static func nutrients(for food: Food, grams: Double) -> NutrientProfile {
        food.nutrients(grams: grams)
    }
}

/// Loads the bundled bank once. Being an actor, the work runs off the main thread.
public actor FoodBankLoader {
    public static let shared = FoodBankLoader()

    private var cached: FoodBank?

    public init() {}

    public func bank() throws -> FoodBank {
        if let cached { return cached }
        let bank = try FoodBank.loadBundled()
        cached = bank
        return bank
    }
}

/// foodbank-manifest.json, written by tools/FoodBankBuilder.
public struct FoodBankManifest: Decodable, Equatable, Sendable {
    public struct Source: Decodable, Equatable, Sendable {
        public var key: String
        public var release: String
        public var url: String
        public var sha256: String
        public var records: Int
        public var kept: Int
    }

    public var dataVersion: String
    public var format: Int
    public var builderVersion: String
    public var foodCount: Int
    public var foodbankBytes: Int
    public var nutrientKeys: [String]
    public var nutrientCoverage: [String: Int]
    public var sources: [Source]
}

/// JSONSerialization yields NSNumber on Apple platforms and may yield Int or
/// Double on Linux; accept all three.
private func number(_ value: Any?) -> Double? {
    switch value {
    case let double as Double: return double
    case let int as Int: return Double(int)
    case let number as NSNumber: return number.doubleValue
    default: return nil
    }
}
