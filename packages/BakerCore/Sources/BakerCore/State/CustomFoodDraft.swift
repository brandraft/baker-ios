import Foundation
import BakerFoodFacts
import BakerLedger
import BakerNutrition

/// The editable form behind "Create food" and label scans. Values are typed (or read from a
/// label) in the label's basis, per serving or per 100 g, and converted to per 100 g only when
/// the user saves. Nothing reaches the diary until the user confirms the form.
public struct CustomFoodDraft: Equatable, Sendable {
    public typealias Basis = NutritionLabelReading.Basis

    /// Fields the form shows: energy and the three macros (required), then what labels print.
    public static let requiredKeys: [NutrientKey] = FoodFactsProduct.requiredKeys
    public static let optionalKeys: [NutrientKey] = [
        .saturatedFat, .transFat, .cholesterol, .sodium, .fiber, .sugars, .addedSugars,
        .vitaminD, .calcium, .iron, .potassium,
    ]
    public static var formKeys: [NutrientKey] { requiredKeys + optionalKeys }

    /// Highest believable values per 100 g: pure fat is 900 kcal and 100 g.
    static let maximumEnergyPer100g = 950.0
    static let maximumGramsPer100g = 100.0

    private var original: LedgerFood?
    /// True when the draft started from an Open Food Facts product or saved OFF food;
    /// OFF-derived drafts are never uploaded to baker's barcode database (ODbL isolation).
    public private(set) var originatedFromOpenFoodFacts = false
    public var name: String
    public var brand: String
    public var barcode: GTIN?
    public var basis: Basis
    /// What one serving is called ("1 bar"); saved as the food's household portion label.
    public var servingName = ""
    /// Serving weight in grams; required for per-serving values, optional otherwise.
    public var servingGrams: String
    /// Typed values by nutrient, in `basis`.
    public var values: [NutrientKey: String]
    /// Some values came from a label scan (the saved food's source).
    public var readFromLabel: Bool
    /// Values are per 100 ml / servings in ml; baker treats 1 ml as 1 g.
    public var isLiquid: Bool
    /// When true on a newly created barcoded food, uploads product metadata anonymously on save.
    public var shareProductInfo = true

    public init(name: String = "", brand: String = "", barcode: GTIN? = nil, basis: Basis = .perServing,
                servingGrams: String = "", values: [NutrientKey: String] = [:], readFromLabel: Bool = false, isLiquid: Bool = false) {
        self.name = name
        self.brand = brand
        self.barcode = barcode
        self.basis = basis
        self.servingGrams = servingGrams
        self.values = values
        self.readFromLabel = readFromLabel
        self.isLiquid = isLiquid
    }

    /// The ledger stores the definition per 100 g, regardless of its original label basis.
    public init(editing food: LedgerFood) {
        let portion = food.portions.first { $0 != .hundredGrams }
        self.init(name: food.name, brand: food.brand ?? "", barcode: food.barcode.flatMap { GTIN(entered: $0) },
                  basis: portion == nil ? .per100 : .perServing, servingGrams: portion.map { Self.format($0.grams) } ?? "",
                  values: food.nutrients.values.filter { Self.formKeys.contains($0.key) }.mapValues {
                      Self.format($0 * ((portion?.grams ?? 100) / 100))
                  })
        servingName = portion?.label ?? ""
        original = food
        originatedFromOpenFoodFacts = (food.source == .openFoodFacts)
    }

    /// What a barcode lookup already knows (per 100 g), for a label scan to complete.
    public init(product: FoodFactsProduct) {
        self.init(name: product.name ?? "", brand: product.brand ?? "", barcode: product.gtin, basis: .per100,
                  servingGrams: product.portions.first.map { Self.format($0.grams) } ?? "",
                  values: product.nutrients.values.filter { Self.formKeys.contains($0.key) }.mapValues(Self.format),
                  isLiquid: product.isLiquid)
        originatedFromOpenFoodFacts = (product.source != .baker && product.source != .usdaBranded)
    }

    /// True only for brand-new barcoded foods authored or label-scanned independently of Open Food Facts.
    public var isNewIndependentBarcodedFood: Bool {
        original == nil && barcode != nil && !originatedFromOpenFoodFacts
    }

    /// Fills the values a label scan read, in the label's basis. Name, brand and barcode stay;
    /// values the label did not show are cleared when the basis changes, since they would no
    /// longer be in the same basis.
    public mutating func apply(_ reading: NutritionLabelReading) {
        guard !reading.isEmpty else { return }
        if reading.basis != basis {
            values = [:]
            basis = reading.basis
        }
        for (key, value) in reading.values where Self.formKeys.contains(key) {
            values[key] = Self.format(value)
        }
        if let grams = reading.servingGrams { servingGrams = Self.format(grams) }
        isLiquid = isLiquid || reading.isLiquid
        readFromLabel = true
    }

    // MARK: Validation

    public enum Problem: String, Equatable, Sendable {
        case missingName
        case missingRequired
        case invalidNumber
        case missingServing
        case implausible
    }

    public func number(_ key: NutrientKey) -> Double? { Self.parse(values[key] ?? "") }

    /// Calories from the three typed macros (4/4/9), offered while calories are empty.
    public var energyFromMacros: Double? {
        guard let protein = number(.protein), let carbs = number(.carbs), let fat = number(.fat) else { return nil }
        return (4 * protein + 4 * carbs + 9 * fat).rounded()
    }

    private var energyIsEmpty: Bool { (values[.energy] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }

    /// The typed values, with calories filled from the macros when only the macros were typed.
    private var effectiveValues: [NutrientKey: String] {
        guard energyIsEmpty, let energy = energyFromMacros else { return values }
        var out = values
        out[.energy] = Self.format(energy)
        return out
    }

    /// What Save needs next, named on the button and focused on tap.
    public enum Need: Equatable, Sendable {
        case name
        case value(NutrientKey)
        case serving
    }

    public var need: Need? {
        switch problem {
        case .missingName?: return .name
        case .missingRequired?:
            return Self.requiredKeys.first { (effectiveValues[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }.map(Need.value)
        case .missingServing?: return .serving
        default: return nil
        }
    }

    /// The portion label to save: the typed name with a count ("bar" → "1 bar").
    public var servingLabel: String {
        let typed = servingName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return FoodFactsProduct.servingLabel }
        return typed.first.map { $0.isNumber || "½¼¾⅓".contains($0) } == true ? typed : "1 \(typed)"
    }

    public var servingWeight: Double? {
        if let portion = original?.portions.first(where: { $0 != .hundredGrams }), Self.format(portion.grams) == servingGrams {
            return portion.grams
        }
        return Self.parse(servingGrams)
    }

    /// The first problem, or nil when the form can be saved.
    public var problem: Problem? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingName }
        if Self.requiredKeys.contains(where: { (effectiveValues[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }) {
            return .missingRequired
        }
        for key in Self.formKeys {
            let text = (values[key] ?? "").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, Self.parse(text) == nil { return .invalidNumber }
        }
        let servingText = servingGrams.trimmingCharacters(in: .whitespaces)
        if !servingText.isEmpty, !(servingWeight.map { $0 > 0 && $0 <= FoodSelection.maximumGrams } ?? false) {
            return basis == .perServing ? .missingServing : .invalidNumber
        }
        if basis == .perServing, servingWeight == nil { return .missingServing }
        guard let per100 = per100g else { return .invalidNumber }
        let grams = [NutrientKey.protein, .carbs, .fat].compactMap { per100[$0] }
        if (per100[.energy] ?? 0) > Self.maximumEnergyPer100g || grams.contains(where: { $0 > Self.maximumGramsPer100g })
            || grams.reduce(0, +) > Self.maximumGramsPer100g * 1.05 {
            return .implausible
        }
        return nil
    }

    public var canSave: Bool { problem == nil }

    /// Every entered value per 100 g. Nil when a per-serving form has no serving weight.
    public var per100g: NutrientProfile? {
        let factor: Double
        switch basis {
        case .per100:
            factor = 1
        case .perServing:
            guard let serving = servingWeight, serving > 0 else { return nil }
            factor = 100 / serving
        }
        let portion = original?.portions.first { $0 != .hundredGrams }
        let originalBasis: Basis = portion == nil ? .per100 : .perServing
        let originalWeight = portion?.grams ?? 100
        var profile = NutrientProfile()
        for key in Self.formKeys {
            let text = (effectiveValues[key] ?? "").trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            if let saved = original?.nutrients[key], basis == originalBasis,
               values[key] == Self.format(saved * (originalWeight / 100)) {
                profile[key] = basis == .per100 || servingWeight == originalWeight
                    ? saved : saved * (originalWeight / 100) * factor
            } else {
                guard let value = Self.parse(text) else { return nil }
                profile[key] = value * factor
            }
        }
        return profile
    }

    /// The custom food to save, or nil while the form has a problem. Label scans are
    /// `.labelScan`; typed foods `.user`.
    public func ledgerFood(id: String = "custom:\(UUID().uuidString.lowercased())", now: Date = Date()) -> LedgerFood? {
        guard problem == nil, let nutrients = per100g else { return nil }
        let brand = brand.trimmingCharacters(in: .whitespacesAndNewlines)
        let portions = servingWeight.flatMap { $0 > 0 ? [FoodPortion(label: servingLabel, grams: $0)] : nil } ?? []
        if var food = original {
            food.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            food.brand = brand.isEmpty ? nil : brand
            for key in Self.formKeys { food.nutrients[key] = nutrients[key] }
            if let index = food.portions.firstIndex(where: { $0 != .hundredGrams }) {
                let previous = food.portions[index]
                if let weight = servingWeight {
                    food.portions[index] = FoodPortion(label: servingName == previous.label ? previous.label : servingLabel, grams: weight)
                } else {
                    food.portions.remove(at: index)
                }
            } else {
                food.portions.insert(contentsOf: portions, at: 0)
            }
            food.updatedAt = now
            return food
        }
        return LedgerFood(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), brand: brand.isEmpty ? nil : brand,
                          barcode: barcode?.value, source: readFromLabel ? .labelScan : .user,
                          nutrients: nutrients, portions: portions, createdAt: now, updatedAt: now)
    }

    // MARK: Numbers

    public static func parse(_ text: String) -> Double? {
        BakerDecimalParser.parse(text)
    }

    /// Round-trip stored numbers when a form opens for editing.
    static func fieldText(_ value: Double) -> String {
        let text = String(value)
        return text.hasSuffix(".0") ? String(text.dropLast(2)) : text
    }

    /// Up to two decimals, no grouping: `539`, `42.4`, `0.11`.
    public static func format(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if let integer = Int(exactly: rounded) { return String(integer) }
        return String(format: "%.2f", rounded).replacingOccurrences(of: #"0$"#, with: "", options: .regularExpression)
    }
}
