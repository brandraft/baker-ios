import Foundation
import BakerNutrition

extension MacroFactorPlan {
    mutating func attachFoods(_ candidates: [ImportFoodCandidate]) {
        let byName = Dictionary(grouping: candidates) {
            $0.entry.row.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for name in byName.keys.sorted() {
            let ordered = (byName[name] ?? []).sorted { lhs, rhs in
                let left = meals[lhs.meal].items[lhs.item].grams
                let right = meals[rhs.meal].items[rhs.item].grams
                return left == right ? lhs.entry.row.line < rhs.entry.row.line : left > right
            }
            var seeds: [NutritionValues] = []
            var clusters: [[ImportFoodCandidate]] = []
            for candidate in ordered {
                let item = meals[candidate.meal].items[candidate.item]
                let tolerance = 50 / item.grams
                let density = item.per100g
                if let i = seeds.firstIndex(where: { seed in
                    abs(seed.calories - density.calories) <= tolerance && abs(seed.protein - density.protein) <= tolerance
                        && abs(seed.carbs - density.carbs) <= tolerance && abs(seed.fat - density.fat) <= tolerance
                }) {
                    clusters[i].append(candidate)
                } else {
                    seeds.append(density)
                    clusters.append([candidate])
                }
            }
            // Variant age follows its last use; source line breaks ties within a minute.
            let eligible = clusters.filter { cluster in
                let used = cluster.contains { includeLoggedDays || !overlappingDays.contains(meals[$0.meal].day) }
                return used && (includeSingleMealFoods || cluster.contains { $0.meal != cluster[0].meal })
            }
            let variants = eligible.map { cluster in
                (cluster, cluster.map { (meals[$0.meal].createdAt, $0.entry.row.line) }.max(by: <)!)
            }.sorted { $0.1 < $1.1 }
            for (i, variant) in variants.enumerated() {
                let cluster = variant.0
                let seed = cluster[0]
                let members = cluster.sorted { $0.entry.row.line < $1.entry.row.line }
                let anchor = members[0].entry
                let id = Self.foodPrefix + Self.digest("mf1|food|\(name)|\(anchor.anchor)")
                var label = anchor.row.name
                if i + 1 < variants.count {
                    let formatter = DateFormatter()
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.timeZone = zone
                    formatter.dateFormat = "MMM yyyy"
                    label += " (to \(formatter.string(from: variant.1.0)))"
                }
                var portions: [FoodPortion] = []
                var seen = Set<FoodPortion>()
                for member in members {
                    let entry = member.entry
                    if let label = entry.label, let weight = entry.row.servingWeightGrams, entry.row.servingLabel != "g" {
                        let portion = FoodPortion(label: label, grams: weight)
                        if seen.insert(portion).inserted { portions.append(portion) }
                    }
                }
                let density = meals[seed.meal].items[seed.item].nutrientsPer100g!
                let food = LedgerFood(id: id, name: label, source: .imported, nutrients: density, portions: portions,
                                   createdAt: members.map { meals[$0.meal].createdAt }.min()!, updatedAt: variant.1.0)
                if let validated = try? LedgerStore.validated(food) {
                    foods.append(validated)
                    for member in members { meals[member.meal].items[member.item].foodId = id }
                }
            }
        }
    }
}
