import Foundation
import BakerNutrition

public struct MacroFactorPlan: Sendable {
    public internal(set) var meals: [LedgerMeal] = []
    public internal(set) var foods: [LedgerFood] = []
    public private(set) var skipped: [MacroFactorRowError]
    var missingMacrosByMeal: [String: Int] = [:]
    public var missingMacroRows: Int { missingMacrosByMeal.values.reduce(0, +) }
    var mealsWithoutTime: Set<String> = []
    public var missingTimeRows: Int { mealsWithoutTime.count }
    public let overlappingDays: Set<String>
    let parsed: MacroFactorParseResult
    let zone: TimeZone
    let includeLoggedDays: Bool
    let includeSingleMealFoods: Bool

    static func overlapping(_ parsed: MacroFactorParseResult, _ document: LedgerDocument) -> Set<String> {
        Set(document.meals.lazy.filter { !$0.id.hasPrefix(Self.mealPrefix) }.map(\.day))
            .intersection(parsed.rowCountsByDay.keys)
    }

    public init(_ parsed: MacroFactorParseResult, document: LedgerDocument, zone: TimeZone = .current,
                includeLoggedDays: Bool = false, includeSingleMealFoods: Bool = false) {
        self.init(parsed, overlappingDays: Self.overlapping(parsed, document), zone: zone,
                  includeLoggedDays: includeLoggedDays, includeSingleMealFoods: includeSingleMealFoods)
    }

    /// A commit may narrow the reviewed set when a new local meal overlaps it.
    func recheckingOverlap(in document: LedgerDocument) -> Self {
        guard !includeLoggedDays else { return self }
        let excluded = overlappingDays.union(Self.overlapping(parsed, document))
        guard excluded != overlappingDays else { return self }
        return Self(parsed, overlappingDays: excluded, zone: zone, includeLoggedDays: false,
                    includeSingleMealFoods: includeSingleMealFoods)
    }

    private init(_ parsed: MacroFactorParseResult, overlappingDays: Set<String>, zone: TimeZone,
                 includeLoggedDays: Bool, includeSingleMealFoods: Bool) {
        self.parsed = parsed
        self.zone = zone
        self.includeLoggedDays = includeLoggedDays
        self.includeSingleMealFoods = includeSingleMealFoods
        self.overlappingDays = overlappingDays
        skipped = parsed.errors
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var groups: [String: [ImportEntry]] = [:]
        var order: [String] = []
        var slotCounts: [String: Int] = [:]
        var unweighedCounts: [String: Int] = [:]
        for row in parsed.rows {
            guard row.calories != nil else {
                skipped.append(.init(line: row.line, reason: "Missing calories.", day: row.day))
                continue
            }
            let minute = row.localMinute.map(String.init) ?? "notime"
            let slot = "\(row.day)|\(minute)"
            let ordinal = slotCounts[slot, default: 0]
            slotCounts[slot] = ordinal + 1
            let weighed = (row.servingQuantity ?? 0) > 0 && (row.servingWeightGrams ?? 0) > 0
            let kind: String
            if row.localMinute == nil {
                kind = String(ordinal)
            } else if weighed {
                kind = "weighed"
            } else {
                kind = "row|\(unweighedCounts[slot, default: 0])"
                unweighedCounts[slot, default: 0] += 1
            }
            let key = "mf1|meal|\(slot)|\(kind)"
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(ImportEntry(row: row, weighed: weighed, anchor: "\(slot)|\(ordinal)"))
        }
        var candidates: [ImportFoodCandidate] = []
        for key in order {
            guard let entries = groups[key], let first = entries.first else { continue }
            do {
                let meal = try Self.meal(key, entries, first, calendar)
                let included = includeLoggedDays || !overlappingDays.contains(meal.day)
                for (index, entry) in entries.enumerated() {
                    if included && entry.row.localMinute == nil { mealsWithoutTime.insert(meal.id) }
                    if entry.row.protein == nil || entry.row.fat == nil || entry.row.carbs == nil {
                        if included { missingMacrosByMeal[meal.id, default: 0] += 1 }
                    } else if entry.weighed {
                        candidates.append(.init(entry: entry, meal: meals.count, item: index))
                    }
                }
                meals.append(meal)
            } catch {
                skipped += entries.map { .init(line: $0.row.line, reason: String(describing: error), day: $0.row.day) }
            }
        }
        attachFoods(candidates)
        if !includeLoggedDays {
            meals.removeAll { overlappingDays.contains($0.day) }
            skipped.removeAll { $0.day.map(overlappingDays.contains) == true }
        }
        skipped.sort { $0.line < $1.line }
    }

    static func digest(_ canonical: String) -> String {
        String(BakerDigest.sha256Hex(Data(canonical.utf8)).prefix(20))
    }

    private static func meal(_ key: String, _ entries: [ImportEntry], _ first: ImportEntry,
                             _ calendar: Calendar) throws -> LedgerMeal {
        let row = first.row
        let day = row.day.split(separator: "-").compactMap { Int($0) }
        let minute = row.localMinute ?? 720
        let components = DateComponents(year: day[0], month: day[1], day: day[2], hour: minute / 60, minute: minute % 60)
        guard let timestamp = calendar.date(from: components) else {
            throw LedgerError.invalidMeal("Local time does not exist in the import time zone.")
        }
        let id = Self.mealPrefix + digest(key)
        var items: [LedgerMealItem] = []
        for entry in entries where entry.weighed {
            let r = entry.row
            let grams = (r.servingQuantity ?? 0) * (r.servingWeightGrams ?? 0)
            let density = r.nutrients.scaled(by: 100 / grams)
            let storedDensity = NutrientProfile(density.values.mapValues { LedgerRounding.roundTo($0, digits: 3) })
            let totals = NutrientProfile(r.nutrients.values.mapValues { LedgerRounding.roundTo($0, digits: 3) })
            let gramsUnit = r.servingLabel == "g" || entry.label == nil
            items.append(.init(id: "\(id)-\(items.count)", foodId: nil, name: r.name, portionBucket: nil,
                               grams: grams, gramsSource: "imported", per100g: density.nutritionValues,
                               totals: r.nutrients.nutritionValues, servingLabel: gramsUnit ? "100 g" : entry.label,
                               servingQuantity: gramsUnit ? grams / 100 : r.servingQuantity,
                               nutrientsPer100g: storedDensity, nutrients: totals))
        }
        let meal = LedgerMeal(id: id, day: row.day, createdAt: timestamp, updatedAt: timestamp, mealType: "snack",
                              source: "manual", name: entries.map { $0.row.name }.joined(separator: ", "),
                              totals: items.isEmpty ? row.nutrients.nutritionValues : LedgerMeal.totals(of: items),
                              items: items, provenance: .init(calculator: .imported))
        return try LedgerStore.validated(meal)
    }
}

struct ImportEntry {
    let row: MacroFactorFoodLogRow
    let weighed: Bool
    let anchor: String
    var label: String? { row.servingLabel.isEmpty ? nil : "1 " + row.servingLabel }
}

struct ImportFoodCandidate {
    let entry: ImportEntry
    let meal: Int
    let item: Int
}
